# ============================
# AUTO-LAUNCH EM NOVA JANELA
# ============================
if (-not $env:RUNNING_HARDEN_SMALL) {
    $env:RUNNING_HARDEN_SMALL = "1"
    Start-Process powershell -ArgumentList "-NoExit", "-ExecutionPolicy Bypass", "-File `"$PSCommandPath`""
    exit
}

Clear-Host

# ============================
# HEADER
# ============================
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host " DESLIGAMENTO COMPLEMENTAR (SEM RECALL)" -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host ""

function Section($name) {
    Write-Host "`n[$name]" -ForegroundColor Yellow
}

function OK($msg) {
    Write-Host "[OK] $msg" -ForegroundColor Green
}

function CHANGE($msg) {
    Write-Host "[ALTERADO] $msg" -ForegroundColor Cyan
}

function WARN($msg) {
    Write-Host "[ALERTA] $msg" -ForegroundColor Yellow
}

function FAIL($msg) {
    Write-Host "[PROBLEMA] $msg" -ForegroundColor Red
}

function Ensure-Admin {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    if ($isAdmin) {
        OK "Executando com privilegio administrativo"
        return
    }

    WARN "Sem privilegio administrativo; solicitando elevacao"
    $args = "-NoExit", "-ExecutionPolicy Bypass", "-File `"$PSCommandPath`""
    Start-Process powershell -Verb RunAs -ArgumentList $args
    exit
}

function Ensure-RegistryDword {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [int]$Value
    )

    if (-not (Test-Path $Path)) {
        New-Item -Path $Path -Force | Out-Null
        CHANGE "Chave criada: $Path"
    }

    $current = $null
    try {
        $current = (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name
    } catch {
        $current = $null
    }

    if ($current -eq $Value) {
        OK "Politica ja aplicada: $Path -> $Name=$Value"
        return
    }

    New-ItemProperty -Path $Path -Name $Name -PropertyType DWord -Value $Value -Force | Out-Null
    CHANGE "Politica aplicada: $Path -> $Name=$Value"
}

function Remove-AppxByPattern {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Pattern,
        [Parameter(Mandatory = $true)]
        [string]$Label
    )

    $packages = Get-AppxPackage -AllUsers $Pattern
    if (!$packages) {
        OK "$Label nao instalado"
        return
    }

    foreach ($pkg in $packages) {
        try {
            Remove-AppxPackage -AllUsers -Package $pkg.PackageFullName -ErrorAction Stop
            CHANGE "$Label removido: $($pkg.PackageFullName)"
        } catch {
            FAIL "Falha ao remover $Label ($($pkg.PackageFullName)): $($_.Exception.Message)"
        }
    }
}

function Remove-ProvisionedByPattern {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Pattern,
        [Parameter(Mandatory = $true)]
        [string]$Label
    )

    $packages = Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -like $Pattern }
    if (!$packages) {
        OK "Sem provisionamento de $Label"
        return
    }

    foreach ($pkg in $packages) {
        try {
            Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -AllUsers -ErrorAction Stop | Out-Null
            CHANGE "Provisionamento removido ($Label): $($pkg.PackageName)"
        } catch {
            FAIL "Falha ao remover provisionamento de $Label ($($pkg.PackageName)): $($_.Exception.Message)"
        }
    }
}

function Ensure-ServiceStoppedDisabled {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (!$service) {
        OK "Servico ausente: $Name"
        return
    }

    try {
        if ($service.Status -eq "Running") {
            Stop-Service -Name $Name -Force -ErrorAction Stop
            CHANGE "Servico parado: $Name"
        } else {
            OK "Servico ja parado: $Name"
        }
    } catch {
        FAIL "Falha ao parar servico ${Name}: $($_.Exception.Message)"
    }

    try {
        $cfg = Get-CimInstance Win32_Service -Filter "Name='$Name'"
        if ($cfg.StartMode -ne "Disabled") {
            Set-Service -Name $Name -StartupType Disabled -ErrorAction Stop
            CHANGE "Servico desativado no boot: $Name"
        } else {
            OK "Servico ja desativado no boot: $Name"
        }
    } catch {
        FAIL "Falha ao configurar servico ${Name}: $($_.Exception.Message)"
    }
}

function Get-SuspiciousTasksNoRecall {
    $include = '(?i)(copilot|telemetry|compatibility appraiser|programdataupdater|startupapptask|consolidator|usbceip|customer experience|feedback|diagnostic data)'
    $exclude = '(?i)(auditoria ai|office|maintenance(?!task)|appuriverifier|syspartrepair|file history|inputsettings|usersync|mousesync|pensync|touchpadsync|sustainability|tpm)'

    Get-ScheduledTask | Where-Object {
        $isWindowsTask = $_.TaskPath -like "\\Microsoft\\Windows\\*"
        if (-not $isWindowsTask) {
            return $false
        }

        $probe = "$($_.TaskName) $($_.TaskPath)"

        if ([string]::IsNullOrWhiteSpace($probe)) {
            return $false
        }

        if ($probe -notmatch $include) {
            return $false
        }

        if ($exclude -and $probe -match $exclude) {
            return $false
        }

        return $true
    }
}

function DisableOrRemoveTask {
    param(
        [Parameter(Mandatory = $true)]
        $Task
    )

    $taskId = "$($Task.TaskPath)$($Task.TaskName)"

    try {
        Unregister-ScheduledTask -TaskName $Task.TaskName -TaskPath $Task.TaskPath -Confirm:$false -ErrorAction Stop
        CHANGE "Tarefa removida: $taskId"
        return
    } catch {
        WARN "Nao foi possivel remover tarefa $taskId; tentando desativar"
    }

    try {
        $current = Get-ScheduledTask -TaskName $Task.TaskName -TaskPath $Task.TaskPath -ErrorAction Stop
        if ($current.State -ne "Disabled") {
            Disable-ScheduledTask -TaskName $Task.TaskName -TaskPath $Task.TaskPath -ErrorAction Stop | Out-Null
            CHANGE "Tarefa desativada: $taskId"
        } else {
            OK "Tarefa ja desativada: $taskId"
        }
    } catch {
        FAIL "Falha ao desativar tarefa ${taskId}: $($_.Exception.Message)"
    }
}

Ensure-Admin

# ============================
# 1. COPILOT
# ============================
Section "COPILOT"

Remove-AppxByPattern -Pattern "*Copilot*" -Label "Copilot"
Remove-ProvisionedByPattern -Pattern "*Copilot*" -Label "Copilot"
Ensure-RegistryDword -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot" -Name "TurnOffWindowsCopilot" -Value 1

# ============================
# 2. NOTEPAD (IA)
# ============================
Section "NOTEPAD (IA)"

Remove-AppxByPattern -Pattern "*Notepad*" -Label "Notepad"
Remove-ProvisionedByPattern -Pattern "*Notepad*" -Label "Notepad"

# ============================
# 3. POLITICAS AI / CLOUD
# ============================
Section "POLITICAS"

Ensure-RegistryDword -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI" -Name "DisableAIDataAnalysis" -Value 1
Ensure-RegistryDword -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -Name "DisableCloudOptimizedContent" -Value 1

# Bloqueio adicional para reduzir reinstalacao automatica de apps de consumo.
Ensure-RegistryDword -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -Name "DisableWindowsConsumerFeatures" -Value 1

# ============================
# 4. SERVICOS
# ============================
Section "SERVICOS"

Ensure-ServiceStoppedDisabled -Name "DiagTrack"
Ensure-ServiceStoppedDisabled -Name "dmwappushservice"

# ============================
# 5. TAREFAS
# ============================
Section "TAREFAS"

$tasks = Get-SuspiciousTasksNoRecall
if (!$tasks) {
    OK "Nenhuma tarefa suspeita encontrada"
} else {
    foreach ($t in $tasks) {
        DisableOrRemoveTask -Task $t
    }
}

# ============================
# 6. VALIDACAO FINAL (SEM RECALL)
# ============================
Section "VALIDACAO FINAL"

$copilotInstalled = Get-AppxPackage -AllUsers *Copilot*
$copilotProvisioned = Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -like "*Copilot*" }
$copilotPolicy = $null
try {
    $copilotPolicy = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot" -Name "TurnOffWindowsCopilot" -ErrorAction Stop).TurnOffWindowsCopilot
} catch {
    $copilotPolicy = $null
}

$notepadInstalled = Get-AppxPackage -AllUsers *Notepad*
$notepadProvisioned = Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -like "*Notepad*" }

$aiPolicy = $null
$cloudPolicy = $null
$consumerPolicy = $null
try { $aiPolicy = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI" -Name "DisableAIDataAnalysis" -ErrorAction Stop).DisableAIDataAnalysis } catch { $aiPolicy = $null }
try { $cloudPolicy = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -Name "DisableCloudOptimizedContent" -ErrorAction Stop).DisableCloudOptimizedContent } catch { $cloudPolicy = $null }
try { $consumerPolicy = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -Name "DisableWindowsConsumerFeatures" -ErrorAction Stop).DisableWindowsConsumerFeatures } catch { $consumerPolicy = $null }

$diag = Get-Service -Name "DiagTrack" -ErrorAction SilentlyContinue
$dmw = Get-Service -Name "dmwappushservice" -ErrorAction SilentlyContinue
$taskRemaining = Get-SuspiciousTasksNoRecall | Where-Object { $_.State -ne "Disabled" }

if (!$copilotInstalled) { OK "Copilot nao instalado" } else { FAIL "Copilot ainda instalado" }
if (!$copilotProvisioned) { OK "Sem provisionamento de Copilot" } else { FAIL "Copilot ainda provisionado" }
if ($copilotPolicy -eq 1) { OK "Politica Copilot aplicada" } else { FAIL "Politica Copilot nao aplicada" }

if (!$notepadInstalled) { OK "Notepad removido" } else { WARN "Notepad ainda instalado" }
if (!$notepadProvisioned) { OK "Sem provisionamento de Notepad" } else { WARN "Notepad ainda provisionado" }

if ($aiPolicy -eq 1) { OK "Politica AI aplicada" } else { FAIL "Politica AI nao aplicada" }
if ($cloudPolicy -eq 1) { OK "Politica Cloud otimizado aplicada" } else { FAIL "Politica Cloud otimizado nao aplicada" }
if ($consumerPolicy -eq 1) { OK "Bloqueio de consumer features aplicado" } else { WARN "Bloqueio de consumer features nao aplicado" }

if ($diag) {
    $diagMode = (Get-CimInstance Win32_Service -Filter "Name='DiagTrack'").StartMode
    if ($diag.Status -ne "Running" -and $diagMode -eq "Disabled") { OK "DiagTrack parado e desativado" } else { FAIL "DiagTrack nao esta totalmente bloqueado" }
} else {
    OK "DiagTrack ausente"
}

if ($dmw) {
    $dmwMode = (Get-CimInstance Win32_Service -Filter "Name='dmwappushservice'").StartMode
    if ($dmw.Status -ne "Running" -and $dmwMode -eq "Disabled") { OK "dmwappushservice parado e desativado" } else { FAIL "dmwappushservice nao esta totalmente bloqueado" }
} else {
    OK "dmwappushservice ausente"
}

if (!$taskRemaining) {
    OK "Sem tarefa suspeita ativa"
} else {
    WARN "Ainda existem tarefas suspeitas ativas (algumas podem ser protegidas pelo sistema)"
}

Write-Host "`n=========================================" -ForegroundColor Cyan
Write-Host " FIM DO DESLIGAMENTO COMPLEMENTAR" -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan
