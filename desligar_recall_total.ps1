# ============================
# AUTO-LAUNCH EM NOVA JANELA
# ============================
if (-not $env:RUNNING_RECALL_DISABLE) {
    $env:RUNNING_RECALL_DISABLE = "1"
    Start-Process powershell -ArgumentList "-NoExit", "-ExecutionPolicy Bypass", "-File `"$PSCommandPath`""
    exit
}

Clear-Host

# ============================
# HEADER
# ============================
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host " DESATIVACAO TOTAL DE RECALL - WINDOWS 11" -ForegroundColor Cyan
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

function Get-RecallOptionalFeatures {
    Get-WindowsOptionalFeature -Online | Where-Object {
        $_.FeatureName -match '(?i)recall'
    }
}

function Get-RecallCapabilities {
    Get-WindowsCapability -Online | Where-Object {
        $_.Name -match '(?i)recall'
    }
}

function Get-RecallAppxPackages {
    Get-AppxPackage -AllUsers | Where-Object {
        $_.Name -match '(?i)recall' -or $_.PackageFullName -match '(?i)recall'
    }
}

function Get-RecallProvisionedPackages {
    Get-AppxProvisionedPackage -Online | Where-Object {
        $_.DisplayName -match '(?i)recall' -or $_.PackageName -match '(?i)recall'
    }
}

function Get-RecallTasks {
    Get-ScheduledTask | Where-Object {
        $_.TaskName -match '(?i)recall' -or $_.TaskPath -match '(?i)recall'
    }
}

function Get-RecallServices {
    Get-Service | Where-Object {
        $_.Name -match '(?i)recall' -or $_.DisplayName -match '(?i)recall'
    }
}

$global:RequiresRestart = $false

Ensure-Admin

# ============================
# 1. OPTIONAL FEATURES (RECALL)
# ============================
Section "OPTIONAL FEATURES"

$features = Get-RecallOptionalFeatures
if (!$features) {
    OK "Nenhuma optional feature com Recall encontrada"
} else {
    foreach ($feature in $features) {
        if ($feature.State -eq "Disabled" -or $feature.State -eq "DisabledWithPayloadRemoved") {
            OK "Feature ja desativada: $($feature.FeatureName)"
            continue
        }

        try {
            Disable-WindowsOptionalFeature -Online -FeatureName $feature.FeatureName -NoRestart -ErrorAction Stop | Out-Null
            CHANGE "Feature desativada: $($feature.FeatureName)"
            $global:RequiresRestart = $true
        } catch {
            FAIL "Falha ao desativar feature $($feature.FeatureName): $($_.Exception.Message)"
        }
    }
}

# ============================
# 2. CAPABILITIES (RECALL)
# ============================
Section "CAPABILITIES"

$caps = Get-RecallCapabilities
if (!$caps) {
    OK "Nenhuma capability com Recall encontrada"
} else {
    foreach ($cap in $caps) {
        if ($cap.State -eq "NotPresent") {
            OK "Capability ausente: $($cap.Name)"
            continue
        }

        if ($cap.State -ne "Installed") {
            WARN "Capability em estado nao esperado ($($cap.State)): $($cap.Name)"
            continue
        }

        try {
            Remove-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop | Out-Null
            CHANGE "Capability removida: $($cap.Name)"
            $global:RequiresRestart = $true
        } catch {
            FAIL "Falha ao remover capability $($cap.Name): $($_.Exception.Message)"
        }
    }
}

# ============================
# 3. PACOTES APPX (RECALL)
# ============================
Section "PACOTES APPX"

$appx = Get-RecallAppxPackages
if (!$appx) {
    OK "Nenhum pacote Recall instalado"
} else {
    foreach ($pkg in $appx) {
        try {
            Remove-AppxPackage -AllUsers -Package $pkg.PackageFullName -ErrorAction Stop
            CHANGE "Pacote removido: $($pkg.PackageFullName)"
        } catch {
            FAIL "Falha ao remover pacote $($pkg.PackageFullName): $($_.Exception.Message)"
        }
    }
}

$prov = Get-RecallProvisionedPackages
if (!$prov) {
    OK "Nenhum pacote Recall provisionado"
} else {
    foreach ($pkg in $prov) {
        try {
            Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -AllUsers -ErrorAction Stop | Out-Null
            CHANGE "Provisionamento removido: $($pkg.PackageName)"
        } catch {
            FAIL "Falha ao remover provisionamento $($pkg.PackageName): $($_.Exception.Message)"
        }
    }
}

# ============================
# 4. TAREFAS AGENDADAS (RECALL)
# ============================
Section "TAREFAS AGENDADAS"

$tasks = Get-RecallTasks
if (!$tasks) {
    OK "Nenhuma tarefa Recall encontrada"
} else {
    foreach ($task in $tasks) {
        $taskId = "$($task.TaskPath)$($task.TaskName)"

        try {
            Unregister-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -Confirm:$false -ErrorAction Stop
            CHANGE "Tarefa removida: $taskId"
            continue
        } catch {
            WARN "Nao foi possivel remover tarefa $taskId; tentando desativar"
        }

        try {
            if ($task.State -ne "Disabled") {
                Disable-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction Stop | Out-Null
                CHANGE "Tarefa desativada: $taskId"
            } else {
                OK "Tarefa ja desativada: $taskId"
            }
        } catch {
            FAIL "Falha ao desativar tarefa ${taskId}: $($_.Exception.Message)"
        }
    }
}

# ============================
# 5. SERVICOS (RECALL)
# ============================
Section "SERVICOS"

$services = Get-RecallServices
if (!$services) {
    OK "Nenhum servico Recall encontrado"
} else {
    foreach ($svc in $services) {
        try {
            if ($svc.Status -eq "Running") {
                Stop-Service -Name $svc.Name -Force -ErrorAction Stop
                CHANGE "Servico parado: $($svc.Name)"
            } else {
                OK "Servico ja parado: $($svc.Name)"
            }
        } catch {
            FAIL "Falha ao parar servico $($svc.Name): $($_.Exception.Message)"
        }

        try {
            $cfg = Get-CimInstance Win32_Service -Filter "Name='$($svc.Name)'"
            if ($cfg.StartMode -ne "Disabled") {
                Set-Service -Name $svc.Name -StartupType Disabled -ErrorAction Stop
                CHANGE "Servico desativado no boot: $($svc.Name)"
            } else {
                OK "Servico ja desativado no boot: $($svc.Name)"
            }
        } catch {
            FAIL "Falha ao configurar servico $($svc.Name): $($_.Exception.Message)"
        }
    }
}

# ============================
# 6. POLITICAS DE BLOQUEIO
# ============================
Section "POLITICAS"

Ensure-RegistryDword -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI" -Name "DisableAIDataAnalysis" -Value 1

# ============================
# 7. VALIDACAO FINAL
# ============================
Section "VALIDACAO FINAL"

$remainingFeatures = Get-RecallOptionalFeatures | Where-Object { $_.State -notin @("Disabled", "DisabledWithPayloadRemoved") }
$remainingCaps = Get-RecallCapabilities | Where-Object { $_.State -eq "Installed" }
$remainingAppx = Get-RecallAppxPackages
$remainingProv = Get-RecallProvisionedPackages
$remainingTasks = Get-RecallTasks | Where-Object { $_.State -ne "Disabled" }
$remainingServices = Get-RecallServices | Where-Object { $_.Status -eq "Running" -or (Get-CimInstance Win32_Service -Filter "Name='$($_.Name)'").StartMode -ne "Disabled" }

if (!$remainingFeatures) { OK "Feature Recall desativada" } else { FAIL "Ainda ha feature Recall ativa" }
if (!$remainingCaps) { OK "Capabilities Recall removidas" } else { FAIL "Ainda ha capability Recall instalada" }
if (!$remainingAppx) { OK "Sem pacote Recall instalado" } else { FAIL "Ainda ha pacote Recall instalado" }
if (!$remainingProv) { OK "Sem provisionamento Recall" } else { FAIL "Ainda ha provisionamento Recall" }
if (!$remainingTasks) { OK "Sem tarefa Recall ativa" } else { FAIL "Ainda ha tarefa Recall ativa" }
if (!$remainingServices) { OK "Sem servico Recall ativo" } else { FAIL "Ainda ha servico Recall ativo" }

Write-Host "`n=========================================" -ForegroundColor Cyan
Write-Host " FIM DA DESATIVACAO DE RECALL" -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan

if ($global:RequiresRestart) {
    WARN "Reinicie o Windows para concluir a aplicacao completa das alteracoes"
} else {
    OK "Nenhum reinicio obrigatorio detectado"
}
