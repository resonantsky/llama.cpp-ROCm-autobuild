$ErrorActionPreference = 'Stop'
$ServerExe  = "E:\llama.cpp\bin\llama-server.exe"
$PresetFile = "E:\llama.cpp\config\presets.ini"
$ModelsDir  = "E:\llama.cpp\models"
$HostAddr   = "127.0.0.1"
$Port       = 8080
$Url        = "http://${HostAddr}:$Port"

Write-Host "Starting llama.cpp Vulkan Localhost Web UI at $Url ..." -ForegroundColor Cyan
Write-Host "Hardware profile: Ryzen 9 5950X | 128GB DDR4 | RX 6800 16GB (Vulkan FP16)" -ForegroundColor Gray
Write-Host "Press Ctrl+C in this window to stop the server.
" -ForegroundColor Yellow

# Launch browser once port is listening
Start-Job -ScriptBlock {
    param($TargetUrl, $TargetPort)
    for ($i = 0; $i -lt 30; $i++) {
        try {
            $tcp = New-Object System.Net.Sockets.TcpClient("127.0.0.1", $TargetPort)
            $tcp.Close()
            Start-Process $TargetUrl
            break
        } catch {
            Start-Sleep -Milliseconds 500
        }
    }
} -ArgumentList $Url, $Port | Out-Null

# Router Mode: serves built-in WebUI + OpenAI-compatible API (/v1) and swaps models on demand
& $ServerExe `
    --models-preset "$PresetFile" `
    --models-max 1 `
    --host $HostAddr `
    --port $Port `
    --sleep-idle-seconds 600
