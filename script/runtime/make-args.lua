local argparser = require 'runtime.argparser'
local platform  = require 'bee.platform'

--启动时的命令行参数
---@class LuaLS.Args
---@field SERVE_PATH? string
---@field SERVE_ID? integer
---@field LIVETIME? integer
---@field HELP? boolean
---@field VERSION? boolean
---@field CHECK_FORMAT? string
---@field QUIET? boolean
---@field NUM_THREADS? integer
---@field VISUALIZE? string
---@field LUA_VER? string
---@field DOC_OUT_PATH? string
---@field DOC_FILTER? string
---@field DOC_UPDATE? boolean|string
ls.args = {
    -- 指定日志输出目录，默认为 `./log`
    LOGPATH = '$ROOT_PATH/log',
    -- 指定meta文件的生成目录，默认为 `./meta`
    METAPATH = '$ROOT_PATH/meta',
    -- 初始日志路径
    ---@type string|false
    LOGFILE = false,
    -- 是否为开发模式
    DEVELOP = false,
    -- 追踪RPC
    TRACE_RPC = false,
    -- 可选的本机 Tracy 性能采集
    TRACY = false,
    -- 调试器端口号，默认为 11411
    DBGPORT = 11411,
    -- 调试器地址，默认为 '127.0.0.1'
    DBGADDRESS = '127.0.0.1',
    -- 等待调试器连接
    DBGWAIT = false,
    -- 显示语言
    LOCALE = 'auto',
    -- 日志等级
    LOGLEVEL = 'debug',
    -- 全局配置文件的路径
    CONFIGPATH = '',
    -- 使用socket来连接客户端，指定端口号
    SOCKET = 0,
    LISTEN_LOCAL = 0,
    -- 强制接受工作区。默认情况下会拒绝根目录与Home目录作为工作区
    FORCE_ACCEPT_WORKSPACE = false,
    -- 文件名是否区分大小写
    IGNORE_CASE = platform.os == 'windows'
               or platform.os == 'macos'
               or false,
    SAVE_CODER = false,

    -- 命令行：诊断指定工作区
    CHECK = '',
    -- 诊断工作区时需要报告的诊断等级
    ---@type 'Error' | 'Warning' | 'Information' | 'Hint'
    CHECKLEVEL = 'Warning',
    -- 诊断报告生成的文件路径（json），默认为 `$LOGPATH/check.json`
    ---@type string|false
    CHECK_OUT_PATH = false,

    -- 命令行：生成文档
    DOC = '',

    -- 命令行：单元测试
    ---@type boolean|string
    TEST = false,
    -- 命令行：测试指定外部项目路径（配合 --test 使用）
    ---@type boolean|string
    TEST_PROJECT = false,
    -- 测试模式内存护栏上限（GB），Lua 堆超过该值强制退出
    MEM_LIMIT = 10,

    -- 命令行：项目探针（配合 --test project.probe）
    ---@type boolean|string
    PROBE_FILE = false,
    ---@type boolean|string
    PROBE_FILTER = false,
    ---@type boolean|string
    ---@type boolean|string
    PROBE_VAR = false,
    ---@type boolean|string
    PROBE_CODE = false,

    -- 命令行：诊断基线存档 / 比对（配合 --test project.external*）
    ---@type boolean|string
    SAVE = false,
    ---@type boolean|string
    BASELINE = false,
}
local parsed = argparser.parse(arg, true)
for name, key in pairs {
    CHECK_LEVEL = 'CHECKLEVEL',
    CONFIG_PATH = 'CONFIGPATH',
    LOG_PATH = 'LOGPATH',
    LOG_LEVEL = 'LOGLEVEL',
    META_PATH = 'METAPATH',
} do
    if parsed[name] ~= nil then
        parsed[key] = parsed[name]
    end
end
ls.util.tableMerge(ls.args, parsed)
return parsed
