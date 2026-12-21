param([string]$Iverilog = '', [string]$Vvp = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
if (!$Iverilog) {
    $localTool = Join-Path $root '.tools/iverilog/bin/iverilog.exe'
    if (Test-Path -LiteralPath $localTool) { $Iverilog = $localTool }
    else { $Iverilog = (Get-Command iverilog -ErrorAction Stop).Source }
}
if (!$Vvp) { $Vvp = Join-Path (Split-Path -Parent $Iverilog) 'vvp.exe' }
New-Item -ItemType Directory -Force reports | Out-Null
$compile = Start-Process -FilePath $Iverilog -ArgumentList @(
    '-g2005','-Wall','-s','tb_i2cm','-o','reports/i2cm.vvp',
    'rtl/i2cm.v','rtl/i2cm_phy.v','tb/tb_i2cm.v'
) -Wait -PassThru -WindowStyle Hidden -RedirectStandardError reports/compile.log -RedirectStandardOutput reports/compile.stdout.log
Get-Content reports/compile.log
if ($compile.ExitCode -ne 0) { throw 'Verilog compilation failed' }
& $Vvp reports/i2cm.vvp 2>&1 | Tee-Object -FilePath reports/simulation.log
if ($LASTEXITCODE -ne 0) { throw 'Simulation failed' }
if (!(Select-String -Path reports/simulation.log -Pattern 'PASS ALL' -Quiet)) {
    throw 'Testbench did not reach PASS ALL'
}
