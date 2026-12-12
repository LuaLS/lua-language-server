#include <lua.hpp>
#include <tracy/TracyLua.hpp>
#include <mutex>

namespace {
std::mutex lifetime;
unsigned users = 0;

// Stop Tracy before Lua unloads the DLL. DllMain cannot wait for worker threads.
int release(lua_State*) {
    std::lock_guard<std::mutex> guard(lifetime);
    if (--users == 0) {
        tracy::ShutdownProfiler();
    }
    return 0;
}
}

extern "C" __declspec(dllexport) int luaopen_luatracy(lua_State* L) {
    luaL_checkversion(L);
    {
        std::lock_guard<std::mutex> guard(lifetime);
        if (users++ == 0) {
            tracy::StartupProfiler();
        }
    }
    lua_newuserdatauv(L, 0, 0);
    lua_newtable(L);
    lua_pushcfunction(L, release);
    lua_setfield(L, -2, "__gc");
    lua_setmetatable(L, -2);
    luaL_ref(L, LUA_REGISTRYINDEX);

    // LuaRegister sets a global. Keep the module private to the caller.
    lua_getglobal(L, "tracy");
    tracy::LuaRegister(L);
    lua_getglobal(L, "tracy");
    lua_insert(L, -2);
    lua_setglobal(L, "tracy");
    return 1;
}
