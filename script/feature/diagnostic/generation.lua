---@type table<VM, table<Task, true>>
local active = ls.util.weakKTable()

--- 将当前代的诊断任务登记到 VM，收口后解除登记。
---@param vm VM
---@param task Task
return function (vm, task)
    local tasks = active[vm]
    if not tasks then
        tasks = {}
        active[vm] = tasks
        local function cancelActive()
            local previous = active[vm]
            active[vm] = {}
            local current = ls.task.getCurrentTask()
            local pending = {}
            for other in pairs(previous) do
                other.context.diagnosticInvalidated = true
                if other ~= current then
                    pending[#pending+1] = other
                end
            end
            for _, other in ipairs(pending) do
                other:cancel()
            end
            if current and previous[current] then
                current:cancel()
            end
        end
        vm.onGenerationChanged:on(cancelActive)
        -- 工作区 pull 可能已收集旧位置，不能与新版本号配对。push 由文件监听单独刷新。
        vm.onPositionsChanged:on(function ()
            if ls.server?.pullDiagnostics then
                cancelActive()
            end
        end)
    end
    if not tasks[task] then
        tasks[task] = true
        task:bindGC(ls.gc.node(function ()
            tasks[task] = nil
        end))
    end
end
