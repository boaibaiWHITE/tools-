# 一键验收脚本：定位 Godot 4.8 可执行文件，以无头模式运行 validation/acceptance_check.gd，并把 Godot 的退出码原样返回。
# 用法（任意当前目录均可，已在 Windows PowerShell 5.1 实测）：powershell -NoProfile -ExecutionPolicy Bypass -File "<工程目录>\validation\run_acceptance.ps1"
# 如已安装 PowerShell 7，也可把命令里的 powershell 换成 pwsh 执行；本次验收机器未安装 pwsh，故以 Windows PowerShell 5.1 为准。
# 可选参数 -GodotExe：显式指定 Godot 4.8 的 console 可执行文件；不传时依次尝试环境变量 GODOT_BIN、工程上级目录的 godot 文件夹、PATH 中的 godot。
# 退出码：0 = 全部 45 项独立检查通过；1 = 存在失败项（Godot 返回 1）；2 = 未找到可用的 Godot 4.8 可执行文件或工程路径异常（本脚本自身的前置检查失败）。

param(
    [string]$GodotExe = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# 统一把控制台输出编码设为 UTF-8（无 BOM），避免中文结果在 Windows PowerShell 5.1 中显示为乱码。
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

# 以脚本自身位置定位工程根目录（validation 的上一级），这样从任意当前目录执行都能找到主场景与验收脚本。
$projectRoot = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath '..')).Path
$acceptanceScript = Join-Path -Path $projectRoot -ChildPath 'validation\acceptance_check.gd'
if (-not (Test-Path -LiteralPath $acceptanceScript -PathType Leaf)) {
    # 验收脚本缺失时直接返回 2，避免 Godot 报出难以理解的脚本路径错误。
    Write-Host "[验收] 找不到独立验收脚本：$acceptanceScript" -ForegroundColor Red
    exit 2
}

# 收集候选 Godot 可执行文件：显式参数优先，其次环境变量，再次本工作区约定的默认位置，最后是 PATH 中的 godot。
$candidates = New-Object System.Collections.Generic.List[string]
if ($GodotExe -ne '') {
    $candidates.Add($GodotExe)
}
if (-not [string]::IsNullOrWhiteSpace($env:GODOT_BIN)) {
    $candidates.Add($env:GODOT_BIN)
}
$workspaceGodot = Join-Path -Path (Split-Path -Path $projectRoot -Parent) -ChildPath 'godot\Godot_v4.8-stable_win64_console.exe'
$candidates.Add($workspaceGodot)
$commandGodot = Get-Command -Name 'godot' -CommandType Application -ErrorAction SilentlyContinue
if ($null -ne $commandGodot) {
    $candidates.Add($commandGodot.Source)
}

# 逐个候选验证：文件必须存在、能执行 --version，且版本号以 4.8. 开头；显式指定的 -GodotExe 不满足条件时立即报错，不回退到其他路径。
$godotPath = ''
$versionText = ''
foreach ($candidate in $candidates) {
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        continue
    }
    $isExplicit = ($GodotExe -ne '' -and $candidate -eq $GodotExe)
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        if ($isExplicit) {
            Write-Host "[验收] 指定的 Godot 可执行文件不存在：$candidate" -ForegroundColor Red
            exit 2
        }
        continue
    }
    # 先收集 --version 的全部输出再筛选版本行：不能用 Select-Object -First 1 提前截断管道，否则 Godot 可能被中途终止而让 $LASTEXITCODE 变成 -1，导致可用引擎被误判。
    $candidateVersionLines = @(& $candidate --version 2>$null)
    $versionExitCode = $LASTEXITCODE
    $candidateVersion = ''
    foreach ($versionLine in $candidateVersionLines) {
        $trimmedLine = ([string]$versionLine).Trim()
        if ($trimmedLine -match '^\d+\.\d+\.') {
            $candidateVersion = $trimmedLine
            break
        }
    }
    if ($versionExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($candidateVersion)) {
        if ($isExplicit) {
            Write-Host "[验收] 指定的 Godot 无法执行 --version：$candidate" -ForegroundColor Red
            exit 2
        }
        continue
    }
    if ($candidateVersion -match '^4\.8\.') {
        $godotPath = $candidate
        $versionText = $candidateVersion
        break
    }
    if ($isExplicit) {
        Write-Host "[验收] 指定的 Godot 版本不是 4.8（实际：$candidateVersion）：$candidate" -ForegroundColor Red
        exit 2
    }
}
if ($godotPath -eq '') {
    Write-Host '[验收] 未找到 Godot 4.8 可执行文件；请用 -GodotExe 指定，或设置环境变量 GODOT_BIN，或把 Godot 4.8 加入 PATH。' -ForegroundColor Red
    exit 2
}

Write-Host "[验收] 工程目录：$projectRoot"
Write-Host "[验收] Godot：$godotPath（$versionText）"
Write-Host '[验收] 现在以无头模式运行 validation/acceptance_check.gd，下方每行 [通过]/[失败] 对应一项独立检查……'

# 直接调用 Godot 并把标准输出与错误输出透传到当前控制台；不经过管道，避免改变退出码与中文输出编码。
& $godotPath --headless --path $projectRoot --script 'res://validation/acceptance_check.gd'
$godotExitCode = $LASTEXITCODE

# 用中文总结结果，并把 Godot 的退出码原样作为本脚本的退出码，供 CI 或其他脚本判断。
if ($godotExitCode -eq 0) {
    Write-Host '[验收] 完成：Godot 返回 0，全部检查通过。' -ForegroundColor Green
} else {
    Write-Host "[验收] 未通过：Godot 返回 $godotExitCode，请查看上方 [失败] 行并修复后重新运行。" -ForegroundColor Red
}
exit $godotExitCode
