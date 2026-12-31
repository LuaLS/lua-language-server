#include <chrono>
#include <cstdio>
#if !defined(_WIN32)
#include <cerrno>
#include <csignal>
#include <fcntl.h>
#include <sys/wait.h>
#include <unistd.h>
#endif
#include <cstdint>
#include <cstring>
#include <vector>
extern "C" {
#include <lua.h>
#include <lauxlib.h>
#if defined(LUALS_FAST_INDEX)
int luals_offsetindex(lua_State* L);
#endif
}

#if defined(_WIN32)
#include <windows.h>
#include <psapi.h>
#elif defined(__APPLE__)
#include <mach/mach.h>
#include <malloc/malloc.h>
#else
#include <time.h>
#if defined(__linux__) && defined(__GLIBC__)
#include <malloc.h>
#endif
#endif

int packGraphColumn(lua_State* L);
int beginGraphTransfer(lua_State* L);
int endGraphTransfer(lua_State* L);
int graphTransferActive(lua_State* L);
int takeGraphColumn(lua_State* L);
int storeGraphData(lua_State* L);
int readGraphData(lua_State* L);
int retainGraphData(lua_State* L);
int openGraphData(lua_State* L);
int encodeJSON(lua_State* L);
int packSnapshotColumn(lua_State* L);
int openSnapshotColumn(lua_State* L);
#if defined(_WIN32)
int packColdData(lua_State* L);
int positionDelta(lua_State* L);
#endif

namespace {
int processMemory(lua_State* L) {
#if defined(_WIN32)
    PROCESS_MEMORY_COUNTERS_EX counters{};
    if (!K32GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&counters), sizeof(counters))) {
        return 0;
    }
    lua_pushinteger(L, static_cast<lua_Integer>(counters.WorkingSetSize));
    lua_pushinteger(L, static_cast<lua_Integer>(counters.PrivateUsage));
    return 2;
#elif defined(__APPLE__)
    mach_task_basic_info_data_t info{};
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS) {
        return 0;
    }
    lua_pushinteger(L, static_cast<lua_Integer>(info.resident_size));
    return 1;
#elif defined(__linux__)
    FILE* file = std::fopen("/proc/self/statm", "r");
    if (!file) return 0;
    unsigned long long pages = 0;
    const int fields = std::fscanf(file, "%*s %llu", &pages);
    std::fclose(file);
    const long pageSize = sysconf(_SC_PAGESIZE);
    if (fields != 1 || pageSize <= 0) return 0;
    lua_pushinteger(L, static_cast<lua_Integer>(pages * pageSize));
    return 1;
#else
    return 0;
#endif
}

#if defined(HEAP_OPTIMIZE_RESOURCES_CURRENT_VERSION) || defined(__APPLE__) || (defined(__linux__) && defined(__GLIBC__))
#define LUALS_HAS_HEAP_TRIM
int trimHeap(lua_State* L) {
#if defined(_WIN32)
    HEAP_OPTIMIZE_RESOURCES_INFORMATION info{};
    info.Version = HEAP_OPTIMIZE_RESOURCES_CURRENT_VERSION;
    lua_pushboolean(L, HeapSetInformation(nullptr, HeapOptimizeResources, &info, sizeof(info)));
#elif defined(__APPLE__)
    lua_pushboolean(L, malloc_zone_pressure_relief(nullptr, 0) != 0);
#else
    lua_pushboolean(L, malloc_trim(0));
#endif
    return 1;
}
#endif

#if defined(_WIN32)
int releaseStdio(lua_State* L) {
    FILE* stream = nullptr;
    const bool ok = freopen_s(&stream, "NUL", "rb", stdin) == 0
                 && freopen_s(&stream, "NUL", "wb", stdout) == 0
                 && freopen_s(&stream, "NUL", "wb", stderr) == 0;
    lua_pushboolean(L, ok);
    return 1;
}
#else
int closeOnExec(lua_State* L) {
    auto* stream = static_cast<luaL_Stream*>(luaL_testudata(L, 1, LUA_FILEHANDLE));
    if (!stream) {
        stream = static_cast<luaL_Stream*>(luaL_testudata(L, 1, "bee::file"));
    }
    const int fd = stream && stream->closef && stream->f ? fileno(stream->f) : -1;
    const int flags = fd >= 0 ? fcntl(fd, F_GETFD) : -1;
    lua_pushboolean(L, flags >= 0 && fcntl(fd, F_SETFD, flags | FD_CLOEXEC) == 0);
    return 1;
}

pid_t startDetached(char* const argv[]) {
    constexpr ssize_t pidSize = sizeof(pid_t);
    int channel[2];
    if (pipe(channel) < 0) return -1;
    const pid_t launcher = fork();
    if (launcher == 0) {
        close(channel[0]);
        if (setsid() < 0) _exit(1);
        const pid_t child = fork();
        if (child < 0) _exit(1);
        if (child == 0) {
            close(channel[1]);
            const int fd = open("/dev/null", O_RDWR);
            if (fd < 0 || dup2(fd, STDIN_FILENO) < 0 || dup2(fd, STDOUT_FILENO) < 0 || dup2(fd, STDERR_FILENO) < 0) {
                _exit(1);
            }
            if (fd > STDERR_FILENO) close(fd);
            execv(argv[0], argv);
            _exit(1);
        }
        ssize_t written;
        do {
            written = write(channel[1], &child, sizeof(child));
        } while (written < 0 && errno == EINTR);
        _exit(written == pidSize ? 0 : 1);
    }
    close(channel[1]);
    pid_t child = -1;
    if (launcher > 0) {
        int status;
        pid_t waited;
        do {
            waited = waitpid(launcher, &status, 0);
        } while (waited < 0 && errno == EINTR);
        const bool reaped = waited == launcher && WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (reaped || (waited < 0 && errno == ECHILD)) {
            ssize_t received;
            do {
                received = read(channel[0], &child, sizeof(child));
            } while (received < 0 && errno == EINTR);
            if (received != pidSize) child = -1;
        }
    }
    close(channel[0]);
    return child;
}

int spawnDetached(lua_State* L) {
    const int count = lua_gettop(L);
    if (count == 0) return 0;
    std::vector<char*> args;
    args.reserve(count + 1);
    for (int i = 1; i <= count; ++i) {
        if (lua_type(L, i) != LUA_TSTRING) return 0;
        size_t size;
        const char* arg = lua_tolstring(L, i, &size);
        if (std::strlen(arg) != size) return 0;
        args.push_back(const_cast<char*>(arg));
    }
    args.push_back(nullptr);
    const pid_t pid = startDetached(args.data());
    if (pid <= 0) return 0;
    lua_pushinteger(L, pid);
    return 1;
}

int processAlive(lua_State* L) {
    const auto id = lua_tointeger(L, 1);
    const auto pid = static_cast<pid_t>(id);
    lua_pushboolean(L, pid > 0 && pid == id && (kill(pid, 0) == 0 || errno == EPERM));
    return 1;
}

int interactiveOutput(lua_State* L) {
    const bool checkInput = lua_toboolean(L, 1);
    lua_pushboolean(L, isatty(STDOUT_FILENO) && isatty(STDERR_FILENO) && (!checkInput || isatty(STDIN_FILENO)));
    return 1;
}
#endif

template <typename Offset>
void narrowOffsets(char* data, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        int32_t value;
        std::memcpy(&value, data + i * sizeof(value), sizeof(value));
        const auto offset = static_cast<Offset>(value);
        std::memcpy(data + i * sizeof(offset), &offset, sizeof(offset));
    }
}

int packIndices(lua_State* L) {
    if (!lua_istable(L, 1) || lua_getmetatable(L, 1) || !lua_isinteger(L, 2)) {
        return 0;
    }
    const auto count = lua_tointeger(L, 2);
    if (count < 1 || count > 0x1000000) {
        return 0;
    }
    luaL_Buffer buffer;
    const auto size = count * sizeof(int32_t);
    char* data = luaL_buffinitsize(L, &buffer, size);
    std::memset(data, 0, size);
    int32_t distance = 0;
    size_t used = 0;
    lua_pushnil(L);
    while (lua_next(L, 1)) {
        if (!lua_isinteger(L, -2) || !lua_isinteger(L, -1)) {
            return 0;
        }
        const auto key = lua_tointeger(L, -2);
        const auto value = lua_tointeger(L, -1);
        if (key < 1 || key > count || value < 1 || value > count || key == value) {
            return 0;
        }
        const auto offset = static_cast<int32_t>(value - key);
        if (offset > distance || offset < -distance) {
            distance = offset > 0 ? offset : -offset;
        }
        std::memcpy(data + (key - 1) * sizeof(offset), &offset, sizeof(offset));
        ++used;
        lua_pop(L, 1);
    }
    const size_t width = distance <= INT8_MAX ? 1 : distance <= INT16_MAX ? 2 : 4;
    constexpr size_t hashEntryBytes = 24;
    if (used * hashEntryBytes < count * width) {
        return 0;
    }
    if (width == 1) {
        narrowOffsets<int8_t>(data, count);
    } else if (width == 2) {
        narrowOffsets<int16_t>(data, count);
    }
    luaL_pushresultsize(&buffer, count * width);
    return 1;
}

template <typename Id, bool iterate>
int readIndex(lua_State* L) {
    if (lua_type(L, 2) != LUA_TNUMBER) {
        return 0;
    }
    size_t size;
    const char* data = lua_tolstring(L, iterate ? 1 : lua_upvalueindex(1), &size);
    auto key = lua_tointeger(L, 2);
    if (!data || key < (iterate ? 0 : 1)) {
        return 0;
    }
    if (!iterate) {
        --key;
    }
    while (static_cast<lua_Unsigned>(key) < size / sizeof(Id)) {
        Id id;
        std::memcpy(&id, data + key * sizeof(Id), sizeof(Id));
        if (id) {
            if (iterate) {
                lua_pushinteger(L, key + 1);
            }
            lua_pushinteger(L, key + 1 + id);
            return iterate ? 2 : 1;
        }
        if (!iterate) {
            break;
        }
        ++key;
    }
    return 0;
}

template <typename Id>
int indexPairs(lua_State* L) {
    lua_pushcfunction(L, (readIndex<Id, true>));
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_pushinteger(L, 0);
    return 3;
}

template <typename Id>
int openIndices(lua_State* L) {
    lua_newtable(L);
    lua_createtable(L, 0, 2);
    lua_pushvalue(L, 1);
#if defined(LUALS_FAST_INDEX)
    lua_pushinteger(L, sizeof(Id));
    lua_pushcclosure(L, luals_offsetindex, 2);
#else
    lua_pushcclosure(L, (readIndex<Id, false>), 1);
#endif
    lua_setfield(L, -2, "__index");
    lua_pushvalue(L, 1);
    lua_pushcclosure(L, indexPairs<Id>, 1);
    lua_setfield(L, -2, "__pairs");
    lua_setmetatable(L, -2);
    return 1;
}

int openIndices(lua_State* L) {
    if (lua_type(L, 1) != LUA_TSTRING || !lua_isinteger(L, 2)) {
        return 0;
    }
    const auto count = lua_tointeger(L, 2);
    if (count < 1 || count > 0x1000000) {
        return 0;
    }
    const auto size = lua_rawlen(L, 1);
    const auto n = static_cast<size_t>(count);
    if (size == n) return openIndices<int8_t>(L);
    if (size == n * 2) return openIndices<int16_t>(L);
    if (size == n * 4) return openIndices<int32_t>(L);
    return 0;
}

struct PrefixPoint {
    int firstEdge = -1;
    int pending = 0;
    int before = -1;
    int start = 0;
    int count = 0;
};

struct PrefixEdge {
    int target;
    int next;
};

int commonPrefixes(lua_State* L) {
    if (!lua_istable(L, 1) || !lua_istable(L, 2) || !lua_istable(L, 3)) {
        return 0;
    }
    const auto size = lua_rawlen(L, 1);
    if (size == 0 || size > 65536) {
        return 0;
    }
    const int n = static_cast<int>(size);
    std::vector<PrefixPoint> points(n);
    std::vector<PrefixEdge> edges;
    edges.reserve(n);
    lua_settop(L, 3);
    lua_createtable(L, 0, n);
    const int ids = lua_gettop(L);
    int offset = 0;
    for (int i = 0; i < n; ++i) {
        if (lua_rawgeti(L, 1, i + 1) != LUA_TTABLE) {
            return 0;
        }
        lua_pushvalue(L, -1);
        if (lua_rawget(L, ids) != LUA_TNIL) {
            return 0;
        }
        lua_pop(L, 1);
        lua_pushvalue(L, -1);
        lua_pushinteger(L, i);
        lua_rawset(L, ids);
        const auto type = lua_rawget(L, 3);
        if (type != LUA_TNIL && type != LUA_TTABLE) {
            return 0;
        }
        const auto count = lua_rawlen(L, -1);
        lua_pop(L, 1);
        if (count > static_cast<size_t>(INT32_MAX - offset)) {
            return 0;
        }
        points[i].start = offset;
        points[i].count = static_cast<int>(count);
        offset += points[i].count;
    }
    for (int i = 0; i < n; ++i) {
        lua_rawgeti(L, 1, i + 1);
        const auto type = lua_rawget(L, 2);
        if (type != LUA_TNIL && type != LUA_TTABLE) {
            return 0;
        }
        const auto count = lua_rawlen(L, -1);
        if (count > 262144 - edges.size() || (i == 0 && count != 0)) {
            return 0;
        }
        points[i].pending = static_cast<int>(count);
        for (int j = 1; j <= points[i].pending; ++j) {
            lua_rawgeti(L, -1, j);
            if (lua_rawget(L, ids) != LUA_TNUMBER) {
                return 0;
            }
            auto& parent = points[static_cast<int>(lua_tointeger(L, -1))];
            lua_pop(L, 1);
            edges.push_back({ i, parent.firstEdge });
            parent.firstEdge = static_cast<int>(edges.size()) - 1;
        }
        lua_pop(L, 1);
    }
    lua_createtable(L, n, 0);
    std::vector<int> ready{ 0 };
    points[0].before = 0;
    while (!ready.empty()) {
        const int index = ready.back();
        ready.pop_back();
        const auto& point = points[index];
        if (point.count && point.start != point.before) {
            continue;
        }
        lua_pushinteger(L, point.before);
        lua_rawseti(L, -2, index + 1);
        const int after = point.before + point.count;
        for (int e = point.firstEdge; e >= 0; e = edges[e].next) {
            auto& target = points[edges[e].target];
            if (target.before == -1) {
                target.before = after;
            }
            if (target.before == after && --target.pending == 0) {
                ready.push_back(edges[e].target);
            }
        }
    }
    return 1;
}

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
#if defined(LUALS_HAS_HEAP_TRIM)
        { "trimHeap", trimHeap },
#endif
#if defined(_WIN32)
        { "packColdData", packColdData },
        { "positionDelta", positionDelta },
        { "releaseStdio", releaseStdio },
#else
        { "closeOnExec", closeOnExec },
        { "spawnDetached", spawnDetached },
        { "processAlive", processAlive },
        { "interactiveOutput", interactiveOutput },
#endif
        { "encodeJSON", encodeJSON },
        { "processMemory", processMemory },
        { "commonPrefixes", commonPrefixes },
        { "packIndices", packIndices },
        { "packSnapshotColumn", packSnapshotColumn },
        { "openSnapshotColumn", openSnapshotColumn },
        { "packGraphColumn", packGraphColumn },
        { "storeGraphData", storeGraphData },
        { "readGraphData", readGraphData },
        { "retainGraphData", retainGraphData },
        { "openGraphData", openGraphData },
        { "beginGraphTransfer", beginGraphTransfer },
        { "endGraphTransfer", endGraphTransfer },
        { "graphTransferActive", graphTransferActive },
        { "takeGraphColumn", takeGraphColumn },
        { "openIndices", openIndices },
        { "cpu", cpu },
        { "wall", wall },
        { nullptr, nullptr },
    };
    luaL_newlib(L, functions);
    return 1;
}
