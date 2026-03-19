# ============================
# AUTO-LAUNCH EM NOVA JANELA
# ============================
if (-not $env:RUNNING_AUDIT) {
    $env:RUNNING_AUDIT = "1"
    Start-Process powershell -ArgumentList "-NoExit", "-ExecutionPolicy Bypass", "-File `"$PSCommandPath`""
    exit
}

Clear-Host

# ============================
# HEADER
# ============================
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host " AUDITORIA DE IA / CLOUD - WINDOWS 11" -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host ""

function Section($name) {
    Write-Host "`n[$name]" -ForegroundColor Yellow
}

function OK($msg) {
    Write-Host "[OK] $msg" -ForegroundColor Green
}

function WARN($msg) {
    Write-Host "[ALERTA] $msg" -ForegroundColor Yellow
}

function FAIL($msg) {
    Write-Host "[PROBLEMA] $msg" -ForegroundColor Red
}

function Get-Reg($path, $name) {
    try {
        (Get-ItemProperty -Path $path -Name $name -ErrorAction Stop).$name
    } catch { $null }
}

function Test-MatchWithExclusions($text, $includeRegex, $excludeRegex) {
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $false
    }

    if ($text -notmatch $includeRegex) {
        return $false
    }

    if ($excludeRegex -and $text -match $excludeRegex) {
        return $false
    }

    return $true
}

# ============================
# 1. RECALL
# ============================
Section "RECALL"

$recall = Get-WindowsOptionalFeature -Online | Where-Object {$_.FeatureName -like "*Recall*"}

if (!$recall) {
    OK "Recall nao encontrado"
} else {
    foreach ($f in $recall) {
        if ($f.State -in @("Disabled", "DisabledWithPayloadRemoved")) {
            OK "Recall presente porem desativado ($($f.State))"
        } elseif ($f.State -in @("DisablePending", "EnablePending")) {
            WARN "Recall em estado pendente ($($f.State)); reinicie para concluir"
        } elseif ($f.State -eq "Enabled") {
            FAIL "Recall ainda ativo"
        } else {
            WARN "Recall em estado nao previsto: $($f.State)"
        }
    }
}

$tasks = Get-ScheduledTask | Where-Object {$_.TaskName -like "*Recall*"}
if (!$tasks) {
    OK "Sem tarefas Recall"
} else {
    WARN "Existem tarefas Recall registradas"
}

# ============================
# 2. COPILOT
# ============================
Section "COPILOT"

$app = Get-AppxPackage -AllUsers *Copilot*
if (!$app) {
    OK "Copilot nao instalado"
} else {
    FAIL "Copilot ainda instalado"
}

$prov = Get-AppxProvisionedPackage -Online | Where-Object {$_.DisplayName -like "*Copilot*"}
if (!$prov) {
    OK "Sem provisionamento (nao reinstala)"
} else {
    FAIL "Copilot pode ser reinstalado automaticamente"
}

$policy = Get-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot" "TurnOffWindowsCopilot"

if ($policy -eq 1) {
    OK "Politica desativando Copilot aplicada"
} else {
    WARN "Politica Copilot ausente ou incorreta"
}

# ============================
# 3. NOTEPAD
# ============================
Section "NOTEPAD (IA)"

$np = Get-AppxPackage -AllUsers *Notepad*
if (!$np) {
    OK "Notepad removido"
} else {
    WARN "Notepad ainda instalado (pode conter IA)"
}

$npProv = Get-AppxProvisionedPackage -Online | Where-Object {$_.DisplayName -like "*Notepad*"}
if (!$npProv) {
    OK "Sem provisionamento Notepad"
} else {
    WARN "Notepad pode reinstalar"
}

# ============================
# 4. POLITICAS AI / CLOUD
# ============================
Section "POLITICAS"

$ai = Get-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI" "DisableAIDataAnalysis"
if ($ai -eq 1) {
    OK "AI desativada"
} else {
    WARN "AI pode estar ativa"
}

$cloud = Get-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" "DisableCloudOptimizedContent"
if ($cloud -eq 1) {
    OK "Cloud otimizado desativado"
} else {
    WARN "Cloud otimizado ativo"
}

# ============================
# 5. SERVICOS
# ============================
Section "SERVICOS"

# Somente sinais de IA/telemetria nativos do Windows.
$serviceIncludeRegex = '(?i)(copilot|recall|windowsai|telemetry|diagtrack|dmwappush|connected user experiences|customer experience|diagnostic data)'
$serviceExcludeRegex = '(?i)(nvidia|nvcontainer|sysmain|fabric|intel|amd|realtek|bluetooth|audio|display|driver|office)'

$services = Get-Service | Where-Object {
    $probe = "$($_.Name) $($_.DisplayName)"
    Test-MatchWithExclusions $probe $serviceIncludeRegex $serviceExcludeRegex
}

if (!$services) {
    OK "Nenhum servico suspeito"
} else {
    foreach ($s in $services) {
        if ($s.Status -eq "Running") {
            WARN "Servico ativo: $($s.Name)"
        } else {
            OK "Servico parado: $($s.Name)"
        }
    }
}

# ============================
# 6. TAREFAS AGENDADAS
# ============================
Section "TAREFAS"

# Limita a tarefas da Microsoft/Windows com padrão conhecido de IA/telemetria.
$taskIncludeRegex = '(?i)(copilot|recall|telemetry|compatibility appraiser|programdataupdater|startupapptask|consolidator|usbceip|customer experience|feedback|diagnostic data)'
$taskExcludeRegex = '(?i)(auditoria ai|office|maintenance(?!task)|appuriverifier|syspartrepair|file history|inputsettings|usersync|mousesync|pensync|touchpadsync|sustainability|tpm)'

$tasks = Get-ScheduledTask | Where-Object {
    $isWindowsTask = $_.TaskPath -like "\\Microsoft\\Windows\\*"
    if (-not $isWindowsTask) {
        return $false
    }

    $probe = "$($_.TaskName) $($_.TaskPath)"
    Test-MatchWithExclusions $probe $taskIncludeRegex $taskExcludeRegex
}

$tasks = $tasks | Where-Object { $_.State -ne "Disabled" }

if (!$tasks) {
    OK "Nenhuma tarefa suspeita ativa"
} else {
    foreach ($t in $tasks) {
        WARN "Tarefa encontrada: $($t.TaskName)"
    }
}

# ============================
# RESUMO FINAL
# ============================
Write-Host "`n=========================================" -ForegroundColor Cyan
Write-Host " FIM DA AUDITORIA" -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan