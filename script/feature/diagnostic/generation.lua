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
        vm.onGenerationChanged:on(function ()
            local previous = active[vm]
            active[vm] = {}
            local current = ls.task.getCurrentTask()
            local pending = {}
            for other in pairs(previous) do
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
        end)
    end
    if not tasks[task] then
        tasks[task] = true
        task:bindGC(ls.gc.node(function ()
            tasks[task] = nil
        end))
    end
end
