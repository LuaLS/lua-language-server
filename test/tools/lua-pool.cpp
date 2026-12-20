#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <array>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <unordered_set>
extern "C" {
#include <lua.h>
#include <lauxlib.h>
}

namespace {
enum class Mode { forward, reinstall, separate, switchPolicy };

void* allocationBase(const void* pointer) {
    MEMORY_BASIC_INFORMATION info{};
    if (pointer) VirtualQuery(pointer, &info, sizeof(info));
    return info.AllocationBase;
}

struct Observer {
    lua_Alloc original;
    void* context;
    void* pool;
    std::unordered_set<void*> live;
    bool separate = false;
    bool external = false;
    bool nested = false;
    bool pooled = false;
    bool valid = true;
    void* extra = nullptr;
};

void* observe(void* context, void* pointer, size_t before, size_t after) {
    auto& state = *static_cast<Observer*>(context);
    if (state.separate) {
        if (pointer && allocationBase(pointer) == state.pool) {
            state.valid = false;
            return state.original(state.context, pointer, before, after);
        }
        if (after) return std::realloc(pointer, after);
        std::free(pointer);
        return nullptr;
    }
    if (!pointer && !state.nested && !state.external && after <= 256) {
        state.nested = true;
        lua_State* inner = luaL_newstate();
        if (!inner) {
            state.valid = false;
            return nullptr;
        }
        void* ud;
        auto allocator = lua_getallocf(inner, &ud);
        Observer child{allocator, ud, nullptr};
        child.nested = true;
        lua_setallocf(inner, observe, &child);
        lua_newtable(inner);
        lua_close(inner);
        if (!child.valid || !child.live.empty()) state.valid = false;
    }
    if (!pointer && !before && after >= 160 && after <= 256 && !state.external && state.pool && !state.extra) {
        state.extra = state.original(state.context, nullptr, 0, after);
    }
    void* result = state.original(state.context, pointer, before, after);
    if (pointer && (!after || result)) state.live.erase(pointer);
    if (result) {
        bool pooled = allocationBase(result) == state.pool;
        if (state.external) {
            if (pooled) state.valid = false;
        } else {
            if (!state.live.insert(result).second) state.valid = false;
            if (pooled) state.pooled = true;
        }
    }
    return result;
}

bool checkExplicitContext() {
    int marker;
    lua_State* L = lua_newstate(luaL_alloc, &marker, 0);
    if (!L) return false;
    void* context;
    bool valid = lua_getallocf(L, &context) == luaL_alloc && context == &marker;
    lua_newtable(L);
    lua_close(L);
    return valid;
}

bool check(Mode mode, bool direct) {
    lua_State* L = direct ? lua_newstate(luaL_alloc, nullptr, 0) : luaL_newstate();
    if (!L) return false;
    lua_newtable(L);
    void* context;
    auto original = lua_getallocf(L, &context);
    Observer state{original, context, allocationBase(lua_topointer(L, 1))};
    state.separate = mode == Mode::separate;
    lua_setallocf(L, observe, &state);
    for (int round = 0; round < 4; ++round) {
        if (round == 2 && mode == Mode::switchPolicy) {
            state.separate = true;
            lua_setallocf(L, observe, &state);
        }
        lua_createtable(L, 100, 0);
        for (int i = 1; i <= 240; ++i) {
            lua_createtable(L, i % 40, i % 8);
            lua_pushinteger(L, i + round);
            lua_setfield(L, -2, "value");
            lua_rawseti(L, -2, i);
        }
        for (int i = 1; i <= 240; ++i) {
            lua_rawgeti(L, -1, i);
            lua_getfield(L, -1, "value");
            if (lua_tointeger(L, -1) != i + round) state.valid = false;
            lua_pop(L, 2);
        }
        lua_pop(L, 1);
        void* ud;
        auto allocate = lua_getallocf(L, &ud);
        state.external = true;
        auto bytes = static_cast<char*>(allocate(ud, nullptr, 0, 130));
        state.external = false;
        if (!bytes) {
            lua_close(L);
            return false;
        }
        std::memset(bytes, 'a', 121);
        bytes[121] = 0;
        lua_pushexternalstring(L, bytes, 121, allocate, ud);
        if (lua_rawlen(L, -1) != 121) state.valid = false;
        lua_pop(L, 1);
        if (round == 1 && mode == Mode::reinstall) {
            lua_setallocf(L, original, context);
            lua_gc(L, LUA_GCCOLLECT);
            state.live.clear();
            lua_setallocf(L, observe, &state);
        }
        lua_gc(L, LUA_GCCOLLECT);
    }
    if (state.extra) {
        auto bytes = static_cast<char*>(state.extra);
        std::memset(bytes, 'b', 115);
        bytes[115] = 0;
        lua_pushexternalstring(L, bytes, 115, state.original, state.context);
        if (lua_rawlen(L, -1) != 115) state.valid = false;
        lua_pop(L, 1);
        lua_gc(L, LUA_GCCOLLECT);
    }
    lua_close(L);
    return state.valid && (mode == Mode::separate || (state.pooled && state.nested))
        && (mode != Mode::forward || (state.extra && state.live.empty()));
}
}

extern "C" __declspec(dllexport) int verifyPool(lua_State* L) {
    std::atomic<bool> valid = true;
    std::array<std::thread, 4> workers;
    for (auto& worker : workers) {
        worker = std::thread([&] {
            if (!checkExplicitContext()) valid = false;
            for (auto mode : { Mode::forward, Mode::reinstall, Mode::separate, Mode::switchPolicy }) {
                if (!check(mode, false) || !check(mode, true)) valid = false;
            }
        });
    }
    for (auto& worker : workers) worker.join();
    lua_pushboolean(L, valid);
    return 1;
}
