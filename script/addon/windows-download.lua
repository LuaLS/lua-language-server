local M = {}

local command = [=[
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::CheckCertificateRevocationList = $true
$url = [uri]$env:LUALS_DOWNLOAD_URL
$limit = [int]$env:LUALS_DOWNLOAD_LIMIT
$timer = [Diagnostics.Stopwatch]::StartNew()
try {
    for ($i = 0; $i -le 5; $i++) {
        if ($url.Scheme -ne 'https' -or $url.UserInfo) { exit 1 }
        $request = [Net.HttpWebRequest]::Create($url)
        $request.AllowAutoRedirect = $false
        $request.Timeout = [Math]::Max(1, 60000 - [int]$timer.ElapsedMilliseconds)
        $request.ReadWriteTimeout = $request.Timeout
        $response = $request.GetResponse()
        try {
            if ([int]$response.StatusCode -in 301, 302, 303, 307, 308) {
                $url = [uri]::new($url, $response.Headers['Location'])
                continue
            }
            if ([int]$response.StatusCode -ne 200) { exit 1 }
            if ($response.ContentLength -gt $limit) { exit 63 }
            $stream = $response.GetResponseStream()
            $output = [Console]::OpenStandardOutput()
            $buffer = [byte[]]::new(32768)
            $size = 0
            while (($count = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $size += $count
                if ($size -gt $limit) { exit 63 }
                if ($timer.ElapsedMilliseconds -gt 60000) { exit 28 }
                $output.Write($buffer, 0, $count)
            }
            if ($response.ContentLength -ge 0 -and $size -ne $response.ContentLength) { exit 1 }
            exit 0
        } finally {
            $response.Close()
        }
    }
} catch {
    [Console]::Error.WriteLine($_.Exception.GetBaseException().Message)
}
exit 1
]=]

--- 仅在 Schannel 无法执行吊销检查时改用启用了在线吊销检查的系统网络栈。
---@param code integer
---@param message string?
---@return boolean
function M.retry(code, message)
    return code == 35 and message ~= nil and message:lower():find('0x80092012', 1, true) ~= nil
end

--- 通过固定的系统命令下载，地址和字节上限仅作为数据传给子进程。
---@param url string
---@param limit integer
---@return bee.subprocess.spawn_args
function M.request(url, limit)
    return {
        (os.getenv('SystemRoot') or 'C:/Windows') .. '/System32/WindowsPowerShell/v1.0/powershell.exe',
        '-NoLogo', '-NoProfile', '-NonInteractive', '-Command', command,
        env = { LUALS_DOWNLOAD_URL = url, LUALS_DOWNLOAD_LIMIT = tostring(limit) },
        stdout = true, stderr = true, console = 'disable', hideWindow = true,
    }
end

return M
