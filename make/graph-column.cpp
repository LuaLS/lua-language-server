#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>
extern "C" {
#include <lua.h>
#include <lauxlib.h>
}

namespace {
constexpr int maxDepth = 64;
constexpr size_t minBytes = 320;
constexpr size_t maxBytes = 16 * 1024 * 1024;
enum Tag : uint64_t { False, True, Integer, Scalar, Table, Reference, Pinned, End };

struct Writer {
    lua_State* L;
    std::vector<uint8_t> data;
    unsigned tables = 0;
    unsigned pins = 0;
    static constexpr int seen = 2;
    static constexpr int objects = 3;

    void put(uint64_t value) {
        while (value >= 128) {
            data.push_back(static_cast<uint8_t>(value) | 128);
            value >>= 7;
        }
        data.push_back(static_cast<uint8_t>(value));
    }

    template <typename T>
    void scalar(T value, bool floating) {
        data.push_back(floating ? Scalar + 8 : Scalar);
        const auto offset = data.size();
        data.resize(offset + sizeof(value));
        std::memcpy(data.data() + offset, &value, sizeof(value));
    }

    bool preserve(int index) {
        if (lua_getmetatable(L, index)) {
            lua_pop(L, 1);
            return true;
        }
        lua_pushliteral(L, "target");
        const bool write = lua_rawget(L, index) == LUA_TNUMBER;
        lua_pop(L, 1);
        return write;
    }

    bool encode(int index, int depth) {
        if (depth > maxDepth || data.size() >= maxBytes) {
            return false;
        }
        index = lua_absindex(L, index);
        const int type = lua_type(L, index);
        if (type == LUA_TBOOLEAN) {
            data.push_back(lua_toboolean(L, index) ? True : False);
            return true;
        }
        if (type == LUA_TNUMBER) {
            if (!lua_isinteger(L, index)) {
                scalar(lua_tonumber(L, index), true);
            }
            else {
                const auto value = lua_tointeger(L, index);
                const auto bits = static_cast<uint64_t>(value);
                if (bits <= (UINT64_MAX >> 3)) {
                    put((bits << 3) | Integer);
                }
                else {
                    scalar(value, false);
                }
            }
            return true;
        }
        if (type != LUA_TSTRING && type != LUA_TTABLE) {
            return false;
        }
        lua_pushvalue(L, index);
        lua_rawget(L, seen);
        const auto previous = lua_tointeger(L, -1);
        lua_pop(L, 1);
        if (previous) {
            put(previous);
            return true;
        }
        const bool pin = type == LUA_TSTRING || preserve(index);
        if (pin && depth == 0) {
            return false;
        }
        const auto token = pin ? (++pins << 3) | Pinned : (++tables << 3) | Reference;
        lua_pushvalue(L, index);
        lua_pushinteger(L, token);
        lua_rawset(L, seen);
        if (pin) {
            lua_pushvalue(L, index);
            lua_rawseti(L, objects, pins);
            put(token);
            return true;
        }
        const auto length = lua_rawlen(L, index);
        if (length > maxBytes) {
            return false;
        }
        put((static_cast<uint64_t>(length) << 3) | Table);
        lua_pushnil(L);
        while (lua_next(L, index)) {
            if (!encode(-2, depth + 1) || !encode(-1, depth + 1)) {
                return false;
            }
            lua_pop(L, 1);
        }
        data.push_back(End);
        return true;
    }
};

struct Reader {
    lua_State* L;
    const uint8_t* cursor;
    const uint8_t* end;
    unsigned tables = 0;

    template <typename T>
    bool scalar(T& value) {
        if (static_cast<size_t>(end - cursor) < sizeof(value)) {
            return false;
        }
        std::memcpy(&value, cursor, sizeof(value));
        cursor += sizeof(value);
        return true;
    }

    bool decode(int depth) {
        if (depth > maxDepth) {
            return false;
        }
        uint64_t token = 0;
        for (unsigned shift = 0;; shift += 7) {
            if (cursor == end || shift >= 64) {
                return false;
            }
            const auto byte = *cursor++;
            token |= static_cast<uint64_t>(byte & 127) << shift;
            if (byte < 128) {
                break;
            }
        }
        const auto arg = token >> 3;
        switch (token & 7) {
        case False:
        case True:
            lua_pushboolean(L, token == True);
            return true;
        case Integer:
            lua_pushinteger(L, static_cast<lua_Integer>(arg));
            return true;
        case Scalar:
            if (arg == 0) {
                lua_Integer value;
                if (!scalar(value)) return false;
                lua_pushinteger(L, value);
            }
            else {
                lua_Number value;
                if (!scalar(value)) return false;
                lua_pushnumber(L, value);
            }
            return true;
        case Reference:
            return arg <= tables && lua_rawgeti(L, 1, arg) == LUA_TTABLE;
        case Pinned:
            return lua_rawgeti(L, lua_upvalueindex(1), arg) != LUA_TNIL;
        case Table:
            if (arg > maxBytes) return false;
            lua_createtable(L, static_cast<int>(arg), 0);
            lua_pushvalue(L, -1);
            lua_rawseti(L, 1, ++tables);
            while (cursor < end && *cursor != End) {
                if (!decode(depth + 1) || !decode(depth + 1)) return false;
                lua_rawset(L, -3);
            }
            return cursor < end && *cursor++ == End;
        default:
            return false;
        }
    }
};

int restoreColumn(lua_State* L) {
    lua_settop(L, 0);
    size_t size = 0;
    const auto data = reinterpret_cast<const uint8_t*>(lua_tolstring(L, lua_upvalueindex(2), &size));
    if (!data || !lua_istable(L, lua_upvalueindex(1)) || !lua_checkstack(L, maxDepth * 2 + 8)) {
        return 0;
    }
    lua_newtable(L);
    Reader reader{ L, data, data + size };
    if (!reader.decode(0) || reader.cursor != reader.end) {
        return 0;
    }
    return 1;
}
using Buffer = std::vector<uint8_t>;
struct Batch {
    lua_Integer next = 0;
    std::unordered_map<lua_Integer, std::shared_ptr<Buffer>> columns;
    std::unordered_map<lua_Integer, std::shared_ptr<Buffer>> data;
};

std::mutex transferMutex;
std::unordered_map<lua_Integer, Batch> batches;
lua_Integer nextBatch = 0;

using Shared = std::shared_ptr<Buffer>;

// A retained snapshot column may outlive its transfer and be published in a later batch.
constexpr auto sharedBuffer = "luals.graph.buffer";

void pushReference(lua_State* L, Shared value) {
    if (luaL_newmetatable(L, sharedBuffer)) {
        lua_pushcfunction(L, [](lua_State* L) {
            auto owner = static_cast<Shared*>(luaL_testudata(L, 1, sharedBuffer));
            if (owner) {
                std::destroy_at(owner);
                lua_pushnil(L);
                lua_setmetatable(L, 1);
            }
            return 0;
        });
        lua_setfield(L, -2, "__gc");
    }
    auto owner = static_cast<Shared*>(lua_newuserdatauv(L, sizeof(Shared), 0));
    std::construct_at(owner, std::move(value));
    lua_insert(L, -2);
    lua_setmetatable(L, -2);
}

void* freeColumn(void* owner, void*, size_t, size_t) {
    delete static_cast<Shared*>(owner);
    return nullptr;
}

Shared readBuffer(lua_Integer id, lua_Integer key, bool column, bool remove) {
    std::lock_guard<std::mutex> lock(transferMutex);
    auto batch = batches.find(id);
    if (batch == batches.end()) return {};
    auto& entries = column ? batch->second.columns : batch->second.data;
    auto it = entries.find(key);
    if (it == entries.end()) return {};
    auto value = it->second;
    if (remove) entries.erase(it);
    return value;
}

void pushBuffer(lua_State* L, Shared value) {
    auto owner = new Shared(std::move(value));
    const auto& data = **owner;
    lua_pushexternalstring(L, reinterpret_cast<const char*>(data.data()), data.size() - 1, freeColumn, owner);
}
}

int storeGraphData(lua_State* L) {
    if (!lua_isinteger(L, 1)) return 0;
    const auto id = lua_tointeger(L, 1);
    Shared data;
    if (lua_type(L, 2) == LUA_TSTRING) {
        size_t size;
        const auto ptr = reinterpret_cast<const uint8_t*>(lua_tolstring(L, 2, &size));
        data = std::make_shared<Buffer>(ptr, ptr + size + 1);
    } else if (auto ref = static_cast<Shared*>(luaL_testudata(L, 2, sharedBuffer))) {
        data = *ref;
    } else {
        return 0;
    }
    lua_Integer key;
    {
        std::lock_guard<std::mutex> lock(transferMutex);
        auto batch = batches.find(id);
        if (batch == batches.end()) return 0;
        key = ++batch->second.next;
        batch->second.data.emplace(key, std::move(data));
    }
    lua_pushinteger(L, key);
    return 1;
}

int readGraphData(lua_State* L) {
    auto bytes = readBuffer(lua_tointeger(L, 1), lua_tointeger(L, 2), false, lua_toboolean(L, 3));
    if (!bytes) return 0;
    if (lua_toboolean(L, 4)) {
        pushBuffer(L, bytes);
        pushReference(L, std::move(bytes));
        return 2;
    }
    pushBuffer(L, std::move(bytes));
    return 1;
}

int beginGraphTransfer(lua_State* L) {
    lua_Integer id;
    {
        std::lock_guard<std::mutex> lock(transferMutex);
        id = ++nextBatch;
        batches.emplace(id, Batch{});
    }
    lua_pushinteger(L, id);
    return 1;
}

int graphTransferActive(lua_State* L) {
    const auto id = lua_tointeger(L, 1);
    bool active;
    {
        std::lock_guard<std::mutex> lock(transferMutex);
        active = batches.find(id) != batches.end();
    }
    lua_pushboolean(L, active);
    return 1;
}

int endGraphTransfer(lua_State* L) {
    const auto id = lua_tointeger(L, 1);
    Batch dropped;
    {
        std::lock_guard<std::mutex> lock(transferMutex);
        auto batch = batches.find(id);
        if (batch == batches.end()) return 0;
        dropped = std::move(batch->second);
        batches.erase(batch);
    }
    lua_pushinteger(L, static_cast<lua_Integer>(dropped.columns.size()));
    return 1;
}

int takeGraphColumn(lua_State* L) {
    if (!lua_istable(L, 3)) return 0;
    auto bytes = readBuffer(lua_tointeger(L, 1), lua_tointeger(L, 2), true, !lua_toboolean(L, 4));
    if (!bytes) return 0;
    lua_settop(L, 3);
    pushBuffer(L, std::move(bytes));
    lua_pushcclosure(L, restoreColumn, 2);
    return 1;
}

int packGraphColumn(lua_State* L) {
    const auto id = lua_tointeger(L, 2);
    if (!lua_istable(L, 1) || !lua_checkstack(L, maxDepth * 2 + 8)) {
        return 0;
    }
    lua_settop(L, 1);
    lua_newtable(L);
    lua_newtable(L);
    Writer writer{ L, {} };
    if (!writer.encode(1, 0) || writer.data.size() < minBytes) {
        return 0;
    }
    if (id) {
        writer.data.push_back(0);
        auto data = std::make_shared<Buffer>(std::move(writer.data));
        lua_Integer key;
        {
            std::lock_guard<std::mutex> lock(transferMutex);
            auto batch = batches.find(id);
            if (batch == batches.end()) return 0;
            key = ++batch->second.next;
            batch->second.columns.emplace(key, std::move(data));
        }
        lua_pushinteger(L, key);
        return 2;
    }
    lua_pushlstring(L, reinterpret_cast<const char*>(writer.data.data()), writer.data.size());
    lua_pushcclosure(L, restoreColumn, 2);
    return 1;
}
