--- 为本轮诊断扫描创建独立的让出检查点。
---@param factor? integer
---@return async fun()
return function (factor)
    local counter = ls.task.newThrottledDelayer(factor or 500)
    ---@async
    return function ()
        counter:delay()
    end
end
