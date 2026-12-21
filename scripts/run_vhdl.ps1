param([string]$Ghdl = '', [string]$Iverilog = '', [string]$Vvp = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
if (!$Ghdl) {
    $candidate = Join-Path $root '.tools/ghdl/bin/ghdl.exe'
    if (Test-Path -LiteralPath $candidate) { $Ghdl = $candidate }
    else {
        $candidate = Join-Path $root '.tools/ghdl-pkg/ucrt64/bin/ghdl.exe'
        if (Test-Path -LiteralPath $candidate) { $Ghdl = $candidate }
        else { $Ghdl = (Get-Command ghdl -ErrorAction Stop).Source }
    }
}
if (!$Iverilog) {
    $candidate = Join-Path $root '.tools/iverilog/bin/iverilog.exe'
    if (Test-Path -LiteralPath $candidate) { $Iverilog = $candidate }
    else { $Iverilog = (Get-Command iverilog -ErrorAction Stop).Source }
}
if (!$Vvp) { $Vvp = Join-Path (Split-Path -Parent $Iverilog) 'vvp.exe' }
New-Item -ItemType Directory -Force reports/vhdl/work | Out-Null
function Invoke-LoggedTool {
    param([string]$Exe, [string[]]$ToolArgs, [string]$Log)
    $process = Start-Process -FilePath $Exe -ArgumentList $ToolArgs -Wait -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput ($Log+'.log') -RedirectStandardError ($Log+'.stderr.log')
    if (Test-Path ($Log+'.stderr.log')) { Get-Content ($Log+'.stderr.log') }
    if ($process.ExitCode -ne 0) { throw "Tool failed: $Exe; see $Log" }
}
Invoke-LoggedTool $Ghdl @('--version') 'reports/vhdl/tool-version'
Invoke-LoggedTool $Ghdl @('-a','--std=08','--workdir=reports/vhdl/work',
    'rtl/vhdl/i2cm_phy.vhd','rtl/vhdl/i2cm.vhd','tb/vhdl/tb_i2cm.vhd') 'reports/vhdl/analyze'
Invoke-LoggedTool $Ghdl @('-e','--std=08','--workdir=reports/vhdl/work','tb_i2cm') 'reports/vhdl/elaborate'
Invoke-LoggedTool $Ghdl @('-r','--std=08','--workdir=reports/vhdl/work','tb_i2cm',
    '--assert-level=error','--vcd=reports/vhdl/native.vcd') 'reports/vhdl/native'
Get-Content reports/vhdl/native.log
if (!(Select-String -Path reports/vhdl/native.log -Pattern 'PASS VHDL NATIVE ALL' -Quiet)) {
    throw 'Native VHDL testbench did not pass'
}
# Exercise the synthesized VHDL implementation with the existing complete
# Verilog regression. This is behavioral regression, not formal equivalence.
Invoke-LoggedTool $Ghdl @('--synth','--std=08','--workdir=reports/vhdl/work',
    '--out=verilog','i2cm') 'reports/vhdl/synthesized'
$model = Get-Content reports/vhdl/synthesized.log -Raw
Set-Content reports/vhdl/i2cm_synth.v ('`timescale 1ns/1ps' + [Environment]::NewLine + $model) -Encoding ascii
$testbench = Get-Content tb/tb_i2cm.v -Raw
$testbench = $testbench.Replace('reports/i2cm.vcd','reports/vhdl/regression.vcd')
Set-Content reports/vhdl/tb_regression.v $testbench -Encoding ascii
Invoke-LoggedTool $Iverilog @('-g2005','-Wall','-s','tb_i2cm','-o','reports/vhdl/regression.vvp',
    'reports/vhdl/i2cm_synth.v','reports/vhdl/tb_regression.v') 'reports/vhdl/regression-compile'
Invoke-LoggedTool $Vvp @('reports/vhdl/regression.vvp') 'reports/vhdl/regression'
Get-Content reports/vhdl/regression.log
if (!(Select-String -Path reports/vhdl/regression.log -Pattern 'PASS ALL' -Quiet)) {
    throw 'Synthesized VHDL regression did not pass'
}
