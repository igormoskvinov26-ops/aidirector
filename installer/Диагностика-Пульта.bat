@echo off
chcp 65001 >nul
rem Pult diagnostics, single file: double-click it. Writes a Markdown report to
rem the Desktop. Read-only, no passwords or keys in the report.
rem The PowerShell script is embedded below the exit line.
set "PULT_DIAG_SELF=%~f0"
set "PULT_DIAG_HERE=%~dp0"
set "PULT_DIAG_PS=%TEMP%\pult-diagnostics-%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = [IO.File]::ReadAllText($env:PULT_DIAG_SELF, [Text.Encoding]::UTF8); $m = '#PULT-DIAG' + '-SCRIPT'; $i = $s.IndexOf($m); [IO.File]::WriteAllText($env:PULT_DIAG_PS, $s.Substring($i + $m.Length), (New-Object Text.UTF8Encoding($true)))"
powershell -NoProfile -ExecutionPolicy Bypass -File "%PULT_DIAG_PS%"
del /f /q "%PULT_DIAG_PS%" >nul 2>&1
pause
exit /b
#PULT-DIAG-SCRIPT
# ==========================================================================
#  Диагностика Пульта: проверяет всю цепочку подключения и складывает
#  результат в один Markdown-файл на Рабочем столе (и рядом с этим скриптом).
#  Этот файл владелец передаёт разработчику.
#
#  Сначала — сводка с ответом «работает / не работает и на каком шаге»,
#  ниже — подробности: журналы установки, контейнеров, базы.
#
#  Ничего не меняет: только читает. Пароли и ключи в отчёт не попадают:
#  из .env берутся только безопасные строки, в журналах токены затираются.
#
#  Работает, даже если Пульт не запускается: каждая проверка отдельно и с
#  ограничением по времени — зависший Docker не вешает весь сбор.
#
#  Имена переменных латиницей: PowerShell 5.1 читает .ps1 как ANSI, если в
#  файле нет BOM, а с BOM он сохраняется сборкой (installer/build_update.py).
# ==========================================================================
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

$Target = Join-Path $env:LOCALAPPDATA 'RublDirector'
$AppDir = Join-Path $Target 'app'
$EnvFile = Join-Path $AppDir '.env'
$Stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$Desktop = [Environment]::GetFolderPath('Desktop')
$OutName = "диагностика-пульт-$Stamp.md"
$Out = Join-Path $Desktop $OutName

$Lines = New-Object System.Collections.Generic.List[string]
$Summary = New-Object System.Collections.Generic.List[string]

function Add-Line([string]$text) { $Lines.Add($text) | Out-Null }

function Hide-Secrets([string]$text) {
    if (-not $text) { return $text }
    $text = $text -replace '(?i)(bearer\s+)[A-Za-z0-9._\-]+', '$1***'
    $text = $text -replace '(?i)((password|passwd|token|secret|api[_-]?key)\s*[=:]\s*)[^\s,;''"]+', '$1***'
    $text = $text -replace '(?i)(postgresql(\+\w+)?://[^:/\s]+:)[^@\s]+@', '$1***@'
    return $text
}

function Run-Native([string]$exe, [string]$arguments, [int]$timeoutSec = 30) {
    # Внешняя программа с ограничением по времени. stdout и stderr вместе.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    # wsl.exe по умолчанию пишет в UTF-16 — в отчёте была бы каша.
    try { $psi.EnvironmentVariables['WSL_UTF8'] = '1' } catch { }
    try {
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    } catch { }
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    try {
        [void]$p.Start()
    } catch {
        return @{ Code = -1; Text = "не запустилось: $($_.Exception.Message)" }
    }
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutSec * 1000)) {
        try { $p.Kill() } catch { }
        return @{ Code = -2; Text = "не ответило за $timeoutSec с" }
    }
    $text = ($outTask.Result + $errTask.Result).TrimEnd()
    return @{ Code = $p.ExitCode; Text = (Hide-Secrets $text) }
}

function Add-Block([string]$title, [string]$text) {
    Add-Line ""
    Add-Line "### $title"
    Add-Line ""
    Add-Line '```'
    if ([string]::IsNullOrWhiteSpace($text)) { Add-Line '(пусто)' } else { Add-Line $text }
    Add-Line '```'
}

function Check([string]$name, [bool]$ok, [string]$detail) {
    $mark = if ($ok) { 'OK ' } else { 'НЕТ' }
    $Summary.Add("| $mark | $name | $($detail -replace '\|', '/' -replace "`r?`n", ' ') |") | Out-Null
}

# ---------------------------------------------------------------- .env ---
# Только безопасные строки: адрес, порт, имя базы. Никаких паролей/ключей.
$EnvSafe = @{}
$SafeKeys = @('APP_PORT', 'BIND_HOST', 'POSTGRES_DB', 'POSTGRES_USER', 'HUB_URL', 'YCLIENTS_COMPANY_ID')
if (Test-Path $EnvFile) {
    foreach ($line in (Get-Content $EnvFile -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ($line -match '^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$') {
            if ($SafeKeys -contains $Matches[1]) { $EnvSafe[$Matches[1]] = $Matches[2].Trim('"', "'") }
        }
    }
}
$Port = if ($EnvSafe['APP_PORT']) { $EnvSafe['APP_PORT'] } else { '8000' }
$BindHost = if ($EnvSafe['BIND_HOST']) { $EnvSafe['BIND_HOST'] } else { '127.0.0.1' }
$DbUser = if ($EnvSafe['POSTGRES_USER']) { $EnvSafe['POSTGRES_USER'] } else { 'rubl' }
$DbName = if ($EnvSafe['POSTGRES_DB']) { $EnvSafe['POSTGRES_DB'] } else { 'rubl_director' }

Write-Host "Собираю диагностику Пульта, это займёт до двух минут..."

# ---------------------------------------------------------- компьютер ---
$os = $null
try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { }
$osText = if ($os) { "$($os.Caption) $($os.Version), включён с $($os.LastBootUpTime)" } else { 'не удалось узнать' }

$drive = $null
try { $drive = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop } catch { }
$freeGb = if ($drive) { [math]::Round($drive.Free / 1GB, 1) } else { -1 }
Check 'Свободное место на диске' ($freeGb -ge 5) "$freeGb ГБ свободно на $($env:SystemDrive)"

Check 'Папка Пульта' (Test-Path $AppDir) $AppDir
Check 'Файл настроек .env' (Test-Path $EnvFile) "порт $Port, доступ $BindHost"

# -------------------------------------------------------------- Docker ---
$dockerExe = 'docker'
$dv = Run-Native $dockerExe 'version --format "{{.Client.Version}} / {{.Server.Version}}"' 20
$dockerOk = ($dv.Code -eq 0)
Check 'Docker отвечает' $dockerOk $dv.Text
$dd = Get-Process -Name 'Docker Desktop' -ErrorAction SilentlyContinue
Check 'Docker Desktop запущен' ($null -ne $dd) $(if ($dd) { 'процесс есть' } else { 'процесса Docker Desktop нет' })

$psA = Run-Native $dockerExe 'ps -a --format "{{.Names}}|{{.Status}}|{{.Image}}"' 20
$director = $null; $db = $null
foreach ($row in ($psA.Text -split "`r?`n")) {
    $parts = $row -split '\|'
    if ($parts[0] -eq 'rubl_director') { $director = $parts[1] }
    if ($parts[0] -eq 'rubl_db') { $db = $parts[1] }
}
Check 'Контейнер базы rubl_db' ($db -match '^Up') $(if ($db) { $db } else { 'контейнера нет' })
Check 'Контейнер Пульта rubl_director' ($director -match '^Up') $(if ($director) { $director } else { 'контейнера нет' })

$insp = Run-Native $dockerExe 'inspect -f "статус={{.State.Status}} перезапусков={{.RestartCount}} код_выхода={{.State.ExitCode}} нехватка_памяти={{.State.OOMKilled}} запущен={{.State.StartedAt}} ошибка={{.State.Error}}" rubl_director' 20

# ------------------------------------------------------------- адреса ---
$health = $null; $healthErr = $null
try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/health" -UseBasicParsing -TimeoutSec 8
    $health = $r.Content
} catch { $healthErr = $_.Exception.Message }
Check "Пульт отвечает на этом компьютере (127.0.0.1:$Port)" ($null -ne $health) $(if ($health) { $health } else { $healthErr })

$ips = @()
try {
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
        Select-Object -ExpandProperty IPAddress)
} catch { }
$lanText = @()
foreach ($ip in $ips) {
    $ok = $false
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect($ip, [int]$Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(3000) -and $c.Connected
        $c.Close()
    } catch { }
    $lanText += "http://${ip}:$Port — " + $(if ($ok) { 'открывается' } else { 'не открывается' })
}
$lanDetail = if ($BindHost -eq '127.0.0.1') {
    'Пульт открыт только на этом компьютере (BIND_HOST=127.0.0.1): с планшетов и телефонов не откроется'
} else { ($lanText -join '; ') }
Check 'Адреса Пульта в сети салона' ($BindHost -ne '127.0.0.1' -and ($lanText -join ' ') -match 'открывается') $lanDetail

# ------------------------------------------------------- внешние связи ---
function Test-Https([string]$url) {
    try {
        $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 10
        return "ответил $($r.StatusCode)"
    } catch {
        $resp = $_.Exception.Response
        if ($resp -ne $null) { return "ответил $([int]$resp.StatusCode)" }
        return "нет связи: $($_.Exception.Message)"
    }
}
$yc = Test-Https 'https://api.yclients.com/api/v1/'
Check 'Связь с YCLIENTS (api.yclients.com)' ($yc -like 'ответил*') $yc

$hubUrl = $EnvSafe['HUB_URL']
if (-not $hubUrl -and $dockerOk) {
    $q = Run-Native $dockerExe "exec rubl_db psql -U $DbUser -d $DbName -At -c ""select value from app_settings where key='HUB_URL'""" 20
    if ($q.Code -eq 0 -and $q.Text -match '^https?://') { $hubUrl = $q.Text.Trim() }
}
if ($hubUrl) {
    $hub = Test-Https ($hubUrl.TrimEnd('/') + '/v1/health')
    Check "Связь с общим сервером ($hubUrl)" ($hub -like 'ответил*') "$hub (401 — сервер на месте, ключ проверяется Пультом)"
} else {
    Check 'Общий сервер' $true 'не настроен на этом компьютере'
}

# ------------------------------------------------------------ миграции ---
$mig = Run-Native $dockerExe "exec rubl_db psql -U $DbUser -d $DbName -At -c ""select version_num from alembic_version""" 20
Check 'Версия структуры базы' ($mig.Code -eq 0) $mig.Text

# =========================================================== отчёт ======
Add-Line "# Диагностика Пульта — $(Get-Date -Format 'dd.MM.yyyy HH:mm')"
Add-Line ""
Add-Line "Компьютер: $env:COMPUTERNAME. $osText."
Add-Line ""
Add-Line "## Сводка"
Add-Line ""
Add-Line "| | Проверка | Результат |"
Add-Line "|---|---|---|"
foreach ($s in $Summary) { Add-Line $s }
Add-Line ""
Add-Line "## Подробности"

Add-Block 'Состояние контейнера Пульта' $insp.Text
Add-Block 'docker ps -a' (Run-Native $dockerExe 'ps -a' 20).Text
Add-Block 'Журнал Пульта (rubl_director, последние 300 строк)' (Run-Native $dockerExe 'logs --tail 300 rubl_director' 40).Text
Add-Block 'Журнал базы (rubl_db, последние 80 строк)' (Run-Native $dockerExe 'logs --tail 80 rubl_db' 30).Text

$bootLog = Join-Path $Target 'log\bootstrap.log'
$bootText = if (Test-Path $bootLog) { (Get-Content $bootLog -Tail 150 -Encoding UTF8 -ErrorAction SilentlyContinue) -join "`n" } else { 'нет файла' }
Add-Block 'Журнал установки и запуска (bootstrap.log, последние 150 строк)' (Hide-Secrets $bootText)
$statusFile = Join-Path $Target 'status.txt'
Add-Block 'Последнее состояние запуска (status.txt)' $(if (Test-Path $statusFile) { (Get-Content $statusFile -Encoding UTF8) -join "`n" } else { 'нет файла' })

Add-Block 'Выгрузки из YCLIENTS (последние 8)' (Run-Native $dockerExe "exec rubl_db psql -U $DbUser -d $DbName -P pager=off -c ""select started_at, ok, visits_count, left(error, 300) as error from sync_runs order by id desc limit 8""" 20).Text

$versions = Join-Path $AppDir 'backend\alembic\versions'
$migFiles = if (Test-Path $versions) { (Get-ChildItem $versions -Filter *.py | Select-Object -ExpandProperty Name) -join "`n" } else { 'нет папки' }
Add-Block 'Файлы миграций на диске' $migFiles

Add-Block 'Docker: версия' (Run-Native $dockerExe 'version' 20).Text
Add-Block 'WSL' (Run-Native 'wsl.exe' '-l -v' 20).Text
Add-Block 'Образы Docker' (Run-Native $dockerExe 'images' 20).Text
Add-Block 'Сетевые адреса компьютера' ($ips -join "`n")
Add-Block 'Прокси Windows' (Run-Native 'netsh.exe' 'winhttp show proxy' 10).Text
Add-Block 'Настройки из .env (без паролей и ключей)' (($EnvSafe.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "`n")

$text = ($Lines -join "`r`n")
$utf8 = New-Object System.Text.UTF8Encoding($true)
$saved = $null
# Вторая копия — рядом с тем, что запустили (батник передаёт свою папку).
$HereDir = if ($env:PULT_DIAG_HERE) { $env:PULT_DIAG_HERE } elseif ($PSScriptRoot) { $PSScriptRoot } else { $null }
$Places = @($Out)
if ($HereDir) { $Places += (Join-Path $HereDir $OutName) }
foreach ($path in $Places) {
    try { [System.IO.File]::WriteAllText($path, $text, $utf8); if (-not $saved) { $saved = $path } } catch { }
}

Write-Host ""
if ($saved) {
    Write-Host "Готово. Файл: $saved"
    Write-Host "Отправьте этот файл разработчику."
    try { Start-Process notepad.exe -ArgumentList "`"$saved`"" } catch { }
} else {
    Write-Host "Не удалось сохранить файл ни на Рабочий стол, ни рядом со скриптом."
}
