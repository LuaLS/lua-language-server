#include <chrono>
#include <cstdint>
extern "C" {
#include <lua.h>
#include <lauxlib.h>
}

#if defined(_WIN32)
#include <windows.h>
#elif defined(__APPLE__)
#include <mach/mach.h>
#else
#include <time.h>
#endif

namespace {
int wall(lua_State* L) {
    using namespace std::chrono;
    lua_pushinteger(L, duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count());
    return 1;
}

int cpu(lua_State* L) {
#if defined(_WIN32)
    FILETIME created, exited, kernel, user;
    if (!GetThreadTimes(GetCurrentThread(), &created, &exited, &kernel, &user)) {
        lua_pushnil(L);
        return 1;
    }
    const auto ticks = [](FILETIME t) {
        return (static_cast<uint64_t>(t.dwHighDateTime) << 32) | t.dwLowDateTime;
    };
    lua_pushinteger(L, static_cast<lua_Integer>((ticks(kernel) + ticks(user)) / 10));
#elif defined(__APPLE__)
    thread_basic_info_data_t info{};
    mach_msg_type_number_t count = THREAD_BASIC_INFO_COUNT;
    const auto thread = mach_thread_self();
    const auto result = thread_info(thread, THREAD_BASIC_INFO, reinterpret_cast<thread_info_t>(&info), &count);
    mach_port_deallocate(mach_task_self(), thread);
    if (result != KERN_SUCCESS) {
        lua_pushnil(L);
        return 1;
    }
    const auto usec = [](time_value_t t) {
        return static_cast<lua_Integer>(t.seconds) * 1000000 + t.microseconds;
    };
    lua_pushinteger(L, usec(info.user_time) + usec(info.system_time));
#else
    timespec now{};
    if (clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now) != 0) {
        lua_pushnil(L);
        return 1;
    }
    lua_pushinteger(L, static_cast<lua_Integer>(now.tv_sec) * 1000000 + now.tv_nsec / 1000);
#endif
    return 1;
}
}

extern "C" int luaopen_luals_native(lua_State* L) {
    static const luaL_Reg functions[] = {
        { "cpu", cpu },
        { "wall", wall },
        { nullptr, nullptr },
    };
    luaL_newlib(L, functions);
    return 1;
}
