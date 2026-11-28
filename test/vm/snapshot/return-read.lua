return function (ast)
    local statement = ast.first[ast.root]
    while ast.kind[statement] ~= 'return' do
        statement = assert(ast.next[statement])
    end
    return ast.first[statement]
end
