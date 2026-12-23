[CmdletBinding(DefaultParameterSetName = 'Unit')]
param(
    [ValidateSet('Full', 'Demo')]
    [string]$Flavor = 'Full',
    [Parameter(ParameterSetName = 'Unit')]
    [string[]]$Tests,
    [Parameter(Mandatory, ParameterSetName = 'Connected')]
    [switch]$Connected,
    [Parameter(ParameterSetName = 'Connected')]
    [string]$TestClass,
    [Parameter(ParameterSetName = 'Connected')]
    [string]$SdkHome,
    [string]$JdkHome = $env:JAVA_HOME,
    [switch]$AfterBranchSwitch
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Common.ps1"

$variant = if ($Flavor -eq 'Full') { 'FullDebug' } else { 'DemoDebug' }
if ($Connected) {
    $adb = Find-MovaAdb -SdkHome $SdkHome
    $emulator = Get-MovaEmulator -Adb $adb -RequireOnlyDevice
    Write-Host "Running connected tests on $emulator."
    $tasks = @(":app:connected${variant}AndroidTest")
    if ($TestClass) {
        $tasks += "-Pandroid.testInstrumentationRunnerArguments.class=$TestClass"
    }
} else {
    $tasks = @(":app:test${variant}UnitTest")
    foreach ($filter in $Tests) {
        $tasks += '--tests', $filter
    }
}
Invoke-MovaGradle -GradleArguments $tasks -JdkHome $JdkHome -AfterBranchSwitch:$AfterBranchSwitch
