#include <cstdint>
#include <cstring>
#include <vector>
extern "C" {
#include <lua.h>
#if defined(LUALS_FAST_INDEX)
int luals_snapshotindex(lua_State* L);
#endif
}

namespace {
template <typename T>
void writeIds(lua_State* L, const std::vector<uint32_t>& ids) {
    std::vector<T> values(ids.begin(), ids.end());
    lua_pushlstring(L, reinterpret_cast<const char*>(values.data()), values.size() * sizeof(T));
}

int packValues(lua_State* L, size_t count) {
    lua_newtable(L);
    const int lookup = lua_gettop(L);
    lua_newtable(L);
    const int pool = lua_gettop(L);
    std::vector<uint32_t> ids(count);
    uint32_t used = 0;
    for (size_t i = 0; i < count; ++i) {
        const int type = lua_rawgeti(L, 1, i + 1);
        if (type != LUA_TNIL) {
            uint32_t id = 0;
            if (type != LUA_TNUMBER) {
                lua_pushvalue(L, -1);
                lua_rawget(L, lookup);
                id = static_cast<uint32_t>(lua_tointeger(L, -1));
                lua_pop(L, 1);
            }
            if (!id) {
                id = ++used;
                if (type != LUA_TNUMBER) {
                    lua_pushvalue(L, -1);
                    lua_pushinteger(L, id);
                    lua_rawset(L, lookup);
                }
                lua_pushvalue(L, -1);
                lua_rawseti(L, pool, id);
            }
            ids[i] = id;
        }
        lua_pop(L, 1);
    }
    if (used <= UINT8_MAX) writeIds<uint8_t>(L, ids);
    else if (used <= UINT16_MAX) writeIds<uint16_t>(L, ids);
    else writeIds<uint32_t>(L, ids);
    return 2;
}

template <typename T, bool positions, bool iterate>
int readColumn(lua_State* L) {
    if (lua_type(L, 2) != LUA_TNUMBER) return 0;
    size_t size;
    const auto bytes = lua_tolstring(L, lua_upvalueindex(1), &size);
    auto key = lua_tointeger(L, 2);
    if (!bytes || key < (iterate ? 0 : 1)) return 0;
    if (!iterate) --key;
    for (; static_cast<lua_Unsigned>(key) < size / sizeof(T); ++key) {
        T value;
        std::memcpy(&value, bytes + key * sizeof(T), sizeof(T));
        if (!positions && !value) {
            if (!iterate) return 0;
            continue;
        }
        if (iterate) lua_pushinteger(L, key + 1);
        if constexpr (!positions) {
            lua_rawgeti(L, lua_upvalueindex(2), value);
        }
        else if constexpr (sizeof(T) == 4) {
            lua_pushinteger(L, (static_cast<lua_Integer>(value >> 16) << 32) | (value & 0xffff));
        }
        else {
            lua_pushinteger(L, static_cast<lua_Integer>(value));
        }
        return iterate ? 2 : 1;
    }
    return 0;
}

int nextSelected(lua_State* L) {
    size_t size;
    const auto data = reinterpret_cast<const uint8_t*>(lua_tolstring(L, lua_upvalueindex(1), &size));
    const auto selected = lua_tostring(L, lua_upvalueindex(3));
    auto i = static_cast<size_t>(lua_tointeger(L, lua_upvalueindex(4)));
    while (i < size) {
        const auto id = data[i++];
        if (!selected[id]) continue;
        lua_pushinteger(L, static_cast<lua_Integer>(i));
        lua_pushvalue(L, -1);
        lua_replace(L, lua_upvalueindex(4));
        lua_rawgeti(L, lua_upvalueindex(2), id);
        return 2;
    }
    return 0;
}

int selectIndices(lua_State* L) {
    char selected[256]{};
    const int count = lua_gettop(L);
    const auto n = lua_rawlen(L, lua_upvalueindex(2));
    if (n > UINT8_MAX) return 0;
    for (size_t id = 1; id <= n; ++id) {
        lua_rawgeti(L, lua_upvalueindex(2), id);
        for (int i = 1; i <= count; ++i) {
            if (lua_rawequal(L, -1, i)) {
                selected[id] = 1;
                break;
            }
        }
        lua_pop(L, 1);
    }
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_pushvalue(L, lua_upvalueindex(2));
    lua_pushlstring(L, selected, sizeof(selected));
    lua_pushinteger(L, 0);
    lua_pushcclosure(L, nextSelected, 4);
    return 1;
}

int columnPairs(lua_State* L) {
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_pushnil(L);
    lua_pushinteger(L, 0);
    return 3;
}

int columnLength(lua_State* L) {
    lua_pushvalue(L, lua_upvalueindex(1));
    return 1;
}

template <typename T, bool positions>
int openColumn(lua_State* L) {
    lua_settop(L, 3);
    lua_newtable(L);
    lua_createtable(L, 0, 3);
    lua_pushvalue(L, 1);
    lua_pushvalue(L, 3);
#if defined(LUALS_FAST_INDEX)
    lua_pushinteger(L, sizeof(T));
    lua_pushcclosure(L, luals_snapshotindex, 3);
#else
    lua_pushcclosure(L, (readColumn<T, positions, false>), 2);
#endif
    lua_setfield(L, -2, "__index");
    lua_pushvalue(L, 1);
    lua_pushvalue(L, 3);
    lua_pushcclosure(L, (readColumn<T, positions, true>), 2);
    lua_pushcclosure(L, columnPairs, 1);
    lua_setfield(L, -2, "__pairs");
    lua_pushvalue(L, 2);
    lua_pushcclosure(L, columnLength, 1);
    lua_setfield(L, -2, "__len");
    if constexpr (!positions && sizeof(T) == 1) {
        lua_pushvalue(L, 1);
        lua_pushvalue(L, 3);
        lua_pushcclosure(L, selectIndices, 2);
        lua_setfield(L, -2, "selectIndices");
    }
    lua_setmetatable(L, -2);
    return 1;
}
}

int packSnapshotColumn(lua_State* L) {
    if (!lua_istable(L, 1) || lua_getmetatable(L, 1) || !lua_isinteger(L, 2)) return 0;
    const auto n = lua_tointeger(L, 2);
    if (n < 1 || n > 0x1000000) return 0;
    const auto count = static_cast<size_t>(n);
    if (!lua_toboolean(L, 3)) return packValues(L, count);
    std::vector<uint64_t> values(count);
    bool narrow = true;
    for (size_t i = 0; i < count; ++i) {
        lua_rawgeti(L, 1, i + 1);
        if (!lua_isinteger(L, -1)) return 0;
        const auto value = static_cast<uint64_t>(lua_tointeger(L, -1));
        lua_pop(L, 1);
        values[i] = value;
        if (value & 0xffff0000ffff0000ULL) narrow = false;
    }
    if (narrow) {
        for (size_t i = 0; i < count; ++i) {
            const auto value = static_cast<uint32_t>((values[i] >> 16) | (values[i] & 0xffff));
            std::memcpy(reinterpret_cast<char*>(values.data()) + i * 4, &value, 4);
        }
    }
    lua_pushnil(L);
    lua_pushlstring(L, reinterpret_cast<const char*>(values.data()), count * (narrow ? 4 : 8));
    return 2;
}

int openSnapshotColumn(lua_State* L) {
    if (lua_type(L, 1) != LUA_TSTRING || !lua_isinteger(L, 2)) return 0;
    const auto count = lua_tointeger(L, 2);
    if (count < 1 || count > 0x1000000) return 0;
    const auto n = static_cast<size_t>(count);
    const auto size = lua_rawlen(L, 1);
    if (lua_istable(L, 3)) {
        if (size == n) return openColumn<uint8_t, false>(L);
        if (size == 2 * n) return openColumn<uint16_t, false>(L);
        if (size == 4 * n) return openColumn<uint32_t, false>(L);
    }
    else if (lua_isnoneornil(L, 3)) {
        if (size == 4 * n) return openColumn<uint32_t, true>(L);
        if (size == 8 * n) return openColumn<uint64_t, true>(L);
    }
    return 0;
}
