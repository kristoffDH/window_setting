#########################################################
# 외부 스크립트 로더 호출
#########################################################
# script-loader.ps1은 예전에 profile.ps1(CurrentUserAllHosts)이라 PowerShell이 자동으로 읽었다.
# 이름을 바꿔 자동 로드가 안 되므로 여기서 직접 읽는다 (예전과 같은 순서: 로더 → 폴더 스크립트 → 아래 본문).
$script_loader_file = Join-Path (Split-Path -Parent $PROFILE.CurrentUserCurrentHost) 'script-loader.ps1'

if (Test-Path -LiteralPath $script_loader_file) {
    . $script_loader_file
}
else {
    Write-Warning ("스크립트 로더를 찾지 못했습니다: {0}" -f $script_loader_file)
}


#########################################################
# 셸 초기화 영역 Start - 로드 순서 중요
#########################################################

# init 스크립트 캐시 헬퍼: 캐시 1행(# EXE=경로)에 exe 경로를 기록해 두고,
# exe가 캐시보다 새로우면(업그레이드/재설치) 캐시를 다시 만든다.
# DependentFiles(테마 등 init 결과에 영향을 주는 파일)가 캐시보다 새로울 때도 다시 만든다.
# Get-Command는 세션 첫 호출이 ~200ms라 캐시가 유효한 동안에는 호출하지 않는다.
function Update-InitCache {
    # fnc-ignore
    param(
        [string]$CachePath,
        [string]$Command,
        [scriptblock]$Generate,
        [string[]]$DependentFiles = @()
    )

    # 검사 경로는 cmdlet 초기화 비용(세션 첫 호출 수십 ms)을 피하려고 .NET API만 쓴다.
    $cacheValid = $false
    try {
        if ([System.IO.File]::Exists($CachePath)) {
            $cacheTime = [System.IO.File]::GetLastWriteTime($CachePath)
            $exePath = ([System.IO.File]::ReadAllLines($CachePath)[0]) -replace '^# EXE=', ''
            $exeTime = [System.IO.File]::GetLastWriteTime($exePath)
            $cacheValid = ($exeTime.Year -gt 1700) -and ($cacheTime -gt $exeTime)

            foreach ($dep in $DependentFiles) {
                if ($cacheValid -and
                    [System.IO.File]::Exists($dep) -and
                    [System.IO.File]::GetLastWriteTime($dep) -ge $cacheTime) {
                    $cacheValid = $false
                }
            }
        }
    }
    catch {
        $cacheValid = $false
    }

    if ($cacheValid) {
        return
    }

    $exePath = (Get-Command $Command).Source
    @("# EXE=$exePath") + (& $Generate) | Set-Content $CachePath -Encoding utf8
}

# oh-my-posh: init이 출력하는 스텁은 omp를 업그레이드하기 전까지 항상 같으므로
# 파일로 캐시해 매 시작마다 exe를 띄우는 비용(~300ms)을 줄인다.
# 주의: 스텁 안의 POSH_SESSION_ID는 exe가 init 때 테마와 함께 등록해 둔 값이므로
# 그대로 재사용해야 한다. 다른 값으로 바꾸면 미등록 세션이라 기본 테마로 폴백한다.
$omp_init_cache = "$env:LOCALAPPDATA\pwsh-init-omp.ps1"
$omp_theme_file = "$HOME\.mytheme.omp.json"
$omp_init_gen = { oh-my-posh init pwsh --config "$HOME/.mytheme.omp.json" }

# 테마를 고치면 새 창에서 자동 반영되도록 테마 파일도 캐시 유효성 검사에 포함한다.
# (omp는 init 때 테마를 세션 캐시에 등록하므로, 스텁을 재사용하면 옛 테마가 남는다)
Update-InitCache -CachePath $omp_init_cache -Command 'oh-my-posh' -Generate $omp_init_gen -DependentFiles $omp_theme_file

# 캐시된 스텁에 세션 ID가 없거나(손상), 세션 ID에 연결된 omp 세션 캐시가 지워진
# 경우(oh-my-posh cache clear 등)에는 스텁이 실행돼도 기본 테마로 폴백하므로 다시 만든다.
$omp_stub_text = [System.IO.File]::ReadAllText($omp_init_cache)
$omp_sid = [regex]::Match($omp_stub_text, 'POSH_SESSION_ID = "([^"]+)"').Groups[1].Value
$omp_dir = [regex]::Match($omp_stub_text, "& '([^']+)\\init\.[^']+\.ps1'").Groups[1].Value

if (-not $omp_sid -or ($omp_dir -and -not [System.IO.File]::Exists("$omp_dir\pwsh.$omp_sid.omp.cache"))) {
    Remove-Item $omp_init_cache -ErrorAction SilentlyContinue
    Update-InitCache -CachePath $omp_init_cache -Command 'oh-my-posh' -Generate $omp_init_gen
}

try {
    . $omp_init_cache
}
catch {
    # 캐시가 가리키는 omp 내부 init 파일이 사라진 경우: 캐시를 강제 재생성 후 다시 실행한다.
    Remove-Item $omp_init_cache -ErrorAction SilentlyContinue
    Update-InitCache -CachePath $omp_init_cache -Command 'oh-my-posh' -Generate $omp_init_gen
    . $omp_init_cache
}

# zoxide는 프롬프트 함수를 감싸므로 oh-my-posh 초기화 이후에 실행해야 한다.
# init 출력은 zoxide 버전이 바뀌기 전까지 동일하므로 캐시해 exe 호출을 줄인다.
$zoxide_init_cache = "$env:LOCALAPPDATA\pwsh-init-zoxide.ps1"

Update-InitCache -CachePath $zoxide_init_cache -Command 'zoxide' -Generate { zoxide init powershell }

. $zoxide_init_cache

# PSReadLine
Set-PSReadLineOption -PredictionSource History
Set-PSReadLineOption -PredictionViewStyle ListView
Set-PSReadLineOption -Colors @{ Parameter = '#7E8BA3' }
Set-PSReadLineOption -Colors @{ Operator = '#7E8BA3' }

# 오타는 히스토리 파일에 남기지 않는다. 구문 오류이거나 부르려는 명령이 없으면 MemoryOnly로 돌려
# 이 창에서는 위/아래 키로 불러와 고칠 수 있게 하되 파일에는 쓰지 않는다.
# (Enter 시점에는 실행 결과를 알 수 없으므로, 명령 자체는 정상인데 실패한 경우는 평소처럼 저장된다)
Set-PSReadLineOption -AddToHistoryHandler {
    param([string]$line)

    $both = [Microsoft.PowerShell.AddToHistoryOption]::MemoryAndFile
    $memoryOnly = [Microsoft.PowerShell.AddToHistoryOption]::MemoryOnly

    try {
        # 비밀값이 든 줄을 거르는 PSReadLine 기본 판단을 먼저 따른다.
        $default = [Microsoft.PowerShell.PSConsoleReadLine]::GetDefaultAddToHistoryOption($line)
        if ($default -ne $both) { return $default }

        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($line, [ref]$null, [ref]$errors)
        if ($errors.Count -gt 0) { return $memoryOnly }

        # 이름이 글자 그대로 적힌 명령만 확인한다 (& $exe 처럼 변수로 부르는 건 판단하지 않는다).
        $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)

        foreach ($command in $commands) {
            $name = $command.GetCommandName()
            if (-not $name) { continue }
            if (Get-Command -Name $name -ErrorAction Ignore) { continue }
            if (Test-Path -LiteralPath $name -ErrorAction Ignore) { continue }   # .\script.ps1 처럼 경로로 실행하는 경우

            return $memoryOnly
        }

        return $both
    }
    catch {
        # 판단 중 문제가 생기면 기록이 빠지는 것보다 평소대로 저장하는 편이 낫다.
        return $both
    }
}

#########################################################
# 셸 초기화 영역 End
#########################################################


#########################################################
# 전역 변수 / Alias 영역 Start
#########################################################

# config path setting
$omp_config_file = "$env:HOMEPATH/.mytheme.omp.json"
$history_backup_file_path = "$env:APPDATA/Microsoft/Windows/PowerShell/PSReadLine"
$his_file = "$history_backup_file_path/ConsoleHost_history.txt"

# alias는 호출 시점에 이름이 해석되므로 대상 함수 정의(아래 영역)보다 앞에 둘 수 있다.
Set-Alias ls lsd
Set-Alias vi nvim
Set-Alias grep findstr
Set-Alias zz zi
Set-Alias -Name c -Value ssh-con
Set-Alias his Get-History

#########################################################
# 전역 변수 / Alias 영역 End
#########################################################


#########################################################
# 프롬프트(Oh My Posh) 관리 영역 Start
#########################################################

function Update-OmpTag {
    # fnc-ignore
    # 로컬 IP를 조회해 프롬프트 태그(OMP_TAG)에 반영한다. IP를 못 찾으면 태그를 지운다.
    $ip = $null

    try {
        # UDP connect는 패킷을 보내지 않고 라우팅 테이블 조회만으로 로컬 IP를 결정한다.
        $udp = [System.Net.Sockets.UdpClient]::new()
        try {
            $udp.Connect('8.8.8.8', 53)
            $ip = $udp.Client.LocalEndPoint.Address.IPAddressToString
        }
        finally {
            $udp.Dispose()
        }
    }
    catch {}

    # 라우팅 조회가 실패했거나 무의미한 값이면 기본 게이트웨이가 있는 어댑터에서 조회한다.
    if (-not $ip -or $ip -eq '0.0.0.0' -or $ip.StartsWith('169.254.')) {
        $ip = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
            Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
            Select-Object -ExpandProperty IPv4Address -First 1 |
            Select-Object -ExpandProperty IPAddress -First 1
    }

    if ($ip) {
        $env:OMP_TAG = "IP : $ip"
    }
    else {
        Remove-Item Env:OMP_TAG -ErrorAction SilentlyContinue
    }
}

Update-OmpTag

# SV·DST 연결 상태 표시: 프롬프트가 기다리지 않도록 확인은 별도 runspace에서 하고, 프롬프트는 마지막 결과만 읽는다.
# ssh 포트 대신 ICMP ping을 쓴다 - 포트로 접속을 시도하면 서버 sshd 로그에 기록이 남기 때문.
# Targets는 배열을 통째로 바꿔 끼우고(부분 수정 없음), Results는 대상 IP별 결과라 대상과 결과가 어긋나 읽히지 않는다.
$global:SvProbe = [hashtable]::Synchronized(@{ Targets = @(); Results = [hashtable]::Synchronized(@{}); Started = $false })

function Start-SvProbe {
    # fnc-ignore
    # SV·DST 연결 확인 runspace를 한 번만 띄운다. 대상이 없으면 쉬고, 있으면 5초 간격으로 대상 전부를 동시에 ping 한다.
    if ($global:SvProbe.Started) { return }
    $global:SvProbe.Started = $true

    $ps = [powershell]::Create()
    $null = $ps.AddScript({
        param($state)
        while ($true) {
            $targets = @($state.Targets)
            if ($targets.Count -eq 0) { Start-Sleep -Milliseconds 500; continue }
            $key = $targets -join ','

            # 동기 Send는 창을 닫을 때 끊기지 않아 종료가 최대 1초 늦어진다(실측) → 비동기로 보내고 짧게 나눠 기다린다.
            # 대상마다 Ping 객체를 따로 써야 동시에 보낼 수 있다(한 객체로는 겹쳐 보내지 못함).
            $jobs = foreach ($target in $targets) {
                $task = $null
                try { $task = [System.Net.NetworkInformation.Ping]::new().SendPingAsync($target, 1000) } catch {}
                [pscustomobject]@{ Target = $target; Task = $task }
            }
            while (@($jobs | Where-Object { $_.Task -and -not $_.Task.IsCompleted }).Count -gt 0) { Start-Sleep -Milliseconds 50 }

            foreach ($job in $jobs) {
                $result = 'down'
                if ($job.Task -and $job.Task.Status -eq 'RanToCompletion' -and $job.Task.Result.Status -eq 'Success') { $result = 'up' }
                $state.Results[$job.Target] = $result
            }
            # 더 이상 보지 않는 대상의 결과는 지운다 - 나중에 같은 IP를 다시 고르면 옛 결과 대신 확인 전으로 보이게.
            foreach ($old in @($state.Results.Keys)) { if ($targets -notcontains $old) { $state.Results.Remove($old) } }

            # 다음 확인까지 기다리되, 그 사이 SV·DST가 바뀌면 바로 다시 확인한다.
            for ($i = 0; $i -lt 20 -and (@($state.Targets) -join ',') -eq $key; $i++) { Start-Sleep -Milliseconds 250 }
        }
    }).AddArgument($global:SvProbe)
    $null = $ps.BeginInvoke()
}

function Set-SvPromptState {
    # fnc-ignore
    # oh-my-posh가 프롬프트를 그리기 직전에 부른다. SV·DST 연결 상태(OMP_SVSTATE / OMP_DSTSTATE = up/down/wait)를 마지막 확인 결과로 맞춘다(대기 없음).
    param([bool]$originalStatus)

    $sv = [string]$env:OMP_SVIP
    $dst = [string]$env:OMP_DSTIP

    # 같은 IP면 한 번만 확인한다. 바뀌었을 때만 배열을 새로 끼운다.
    $targets = @()
    if ($sv) { $targets += $sv }
    if ($dst -and $dst -ne $sv) { $targets += $dst }
    if (($targets -join ',') -ne (@($global:SvProbe.Targets) -join ',')) { $global:SvProbe.Targets = $targets }
    if ($targets.Count -gt 0) { Start-SvProbe }

    foreach ($pair in @(@('OMP_SVSTATE', $sv), @('OMP_DSTSTATE', $dst))) {
        if (-not $pair[1]) {
            Remove-Item "Env:$($pair[0])" -ErrorAction SilentlyContinue
            continue
        }
        $result = $global:SvProbe.Results[$pair[1]]
        Set-Item "Env:$($pair[0])" $(if ($result) { $result } else { 'wait' })
    }

    # SV 별 주색(OMP_ACCENT) — VM zsh 테마와 같은 규칙. 별칭에 -m1- · -m2- 가 있으면 그 색, 그 밖은 회색.
    # SV 가 비면(선택 안 함 · 해제 · 취소) 지워서 테마의 기본색을 쓴다. 배지 · 경로 · pwsh · SV 줄 아이콘에 쓰인다.
    $svName = ([string]$env:OMP_SV).ToLower()
    $accent = if (-not $svName) { $null }
        elseif ($svName -match '(^|-)m1(-|$)') { '#67FFF0' }
        elseif ($svName -match '(^|-)m2(-|$)') { '#9AFF87' }
        else { '#7F848E' }
    if ($accent) { $env:OMP_ACCENT = $accent } else { Remove-Item Env:OMP_ACCENT -ErrorAction SilentlyContinue }
}

# omp는 모듈 안에서 자기 Set-PoshContext(빈 함수)를 먼저 찾으므로, 같은 이름의 함수로는 덮이지 않는다(실측).
# alias는 함수보다 먼저 해석되므로 omp 문서대로 전역 alias로 연결한다.
New-Alias -Name Set-PoshContext -Value Set-SvPromptState -Scope Global -Force

function reload
{
    # OMP_TAG를 갱신하고 oh-my-posh 테마를 다시 읽어 프롬프트를 새로고침한다. (프로필 변경은 새 창에서 반영)
    Update-OmpTag

    # omp 모듈을 다시 import하면 zoxide가 감싸 둔 prompt가 덮여 z의 폴더 학습이 끊긴다.
    # 그래서 init CLI로 새 테마 스냅샷만 등록하고 세션 ID/설정 경로 env만 바꾼다 (프롬프트는 매번 이 env로 렌더).
    $stub = (oh-my-posh init pwsh --config "$HOME\.mytheme.omp.json") -join "`n"
    $sessionId = [regex]::Match($stub, '\$env:POSH_SESSION_ID\s*=\s*"([^"]+)"').Groups[1].Value
    $configPath = [regex]::Match($stub, "\`$env:POSH_CONFIG\s*=\s*'([^']+)'").Groups[1].Value

    # 스텁 형식이 바뀌었거나 omp 모듈이 없으면 예전처럼 전체 init으로 폴백한다.
    if (-not $sessionId -or -not $configPath -or -not (Get-Module -Name 'oh-my-posh-core')) {
        $stub | Invoke-Expression
        return
    }

    $env:POSH_SESSION_ID = $sessionId
    $env:POSH_CONFIG = $configPath
}

function del-cache
{
    # oh-my-posh init 캐시(pwsh-init-omp.ps1)를 삭제한다. 새 창에서 현재 테마로 다시 만든다. (테마를 복사해 온 뒤 옛 테마가 남을 때)
    # 복사한 테마는 원래 수정 시각을 유지해 캐시보다 오래돼 보일 수 있어, 자동 재생성이 안 될 때 쓴다.
    $cache = $omp_init_cache

    if (-not (Test-Path -LiteralPath $cache)) {
        Write-Host ("삭제할 캐시가 없습니다: {0}" -f $cache) -ForegroundColor Yellow
        return
    }

    try {
        Remove-Item -LiteralPath $cache -ErrorAction Stop
    }
    catch {
        Write-Error ("캐시 삭제 실패: {0}" -f $_.Exception.Message)
        return
    }

    Write-Host ("oh-my-posh init 캐시를 삭제했습니다: {0}" -f $cache) -ForegroundColor Green
    Write-Host "새 창을 열면 현재 테마로 캐시를 다시 만듭니다." -ForegroundColor DarkCyan
}

#########################################################
# 프롬프트(Oh My Posh) 관리 영역 End
#########################################################


#########################################################
# 설정 파일 열기 / 백업 영역 Start
#########################################################

function config # open powershell profile config-file via vscode
{
    code $PROFILE.CurrentUserCurrentHost
}

function config-lsd # open lsd config-file via vscode
{
    code $env:APPDATA/lsd/config.yaml
}

function config-omp # open oh my posh config-file via vscode
{
    code $omp_config_file
}

function upload-cfg
{
    # PowerShell 프로필(+ 로더, 자동 로드 스크립트)과 oh-my-posh 테마를 win_term 저장소에 복사해 커밋하고 푸시한다.
    # (구 upload-pwsh + upload-omp 통합 — omp-mytheme 별도 저장소는 window_setting에 병합됨, 2026-08-10)
    $originalPath = Get-Location
    cd "C:\Users\hanssak\win_term\window_setting"
    cp $profile ./powershell/
    # 스크립트 로더(script-loader.ps1)와 자동 로드 폴더($my_scripts_dir)의 스크립트도 백업한다.
    # init-cds.ps1은 장비 내부 이름이 들어 있어 저장소에 올리지 않는다.
    # todo-md.ps1은 my-todo 저장소(pwsh\ 사본)에서 관리하므로 올리지 않는다(2026-10-20 사용자 결정).
    cp $script_loader_file ./powershell/
    if ($global:my_scripts_dir -and (Test-Path $global:my_scripts_dir)) {
        $null = New-Item -ItemType Directory -Force -Path ./powershell/scripts
        cp (Join-Path $global:my_scripts_dir '*.ps1') ./powershell/scripts/ -Exclude 'init-cds.ps1', 'todo-md.ps1'
    }
    # oh-my-posh 테마도 같은 저장소의 omp-mytheme 폴더로 복사한다.
    cp $omp_config_file ./omp-mytheme/
    ls;
    git add .; git commit -m "update cfg"; git push;
    Set-Location -Path $originalPath
}

function upload-term
{
    # Windows Terminal 설정 파일을 win_term 저장소에 복사해 커밋하고 푸시한다.
    $originalPath = Get-Location
    cd "C:\Users\hanssak\win_term\window_setting"
    cp "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json" ./window-term.setting.json
    ls;
    git add .; git commit -m "update terminal"; git push;
    Set-Location -Path $originalPath
}

#########################################################
# 설정 파일 열기 / 백업 영역 End
#########################################################


#########################################################
# 여러 pane 동시 실행 대비 (파일 잠금) 영역 Start
#########################################################

function Enter-FileLock {
    # fnc-ignore
    # 여러 pane이 같은 파일을 동시에 고치지 않도록 이름 있는 Mutex를 잡는다. 돌려받은 값을 try/finally에서 Exit-FileLock으로 꼭 푼다.
    # 같은 이름을 잡는 쪽끼리만 먼저 온 순서대로 기다리고, 같은 pane 안에서 겹쳐 잡는 것(중첩 호출)은 바로 통과한다.
    # 먼저 잡은 pane이 도중에 닫혀 버려진 잠금은 넘겨받는다. 제한 시간 안에 못 잡으면 오류로 멈춘다(뒤 작업은 실행되지 않음).
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Name,

        # 다른 프로그램과 같은 Mutex를 써야 할 때만 이름을 직접 준다(예: PSReadLine 히스토리 파일).
        [string]$MutexName,

        [int]$TimeoutSec = 120
    )

    if (-not $MutexName) { $MutexName = 'Local\pws-lock-' + ($Name -replace '[^A-Za-z0-9_.-]', '_') }

    $mutex = [System.Threading.Mutex]::new($false, $MutexName)
    $held = $false

    try {
        try { $held = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $held = $true }

        if (-not $held) {
            Write-Host ("다른 창에서 {0} 작업 중 - 끝나면 이어서 진행합니다..." -f $Name) -ForegroundColor DarkCyan
            $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)

            # 짧게 나눠 기다려야 Ctrl+C로 빠져나올 수 있다.
            while (-not $held -and [DateTime]::UtcNow -lt $deadline) {
                try { $held = $mutex.WaitOne(200) } catch [System.Threading.AbandonedMutexException] { $held = $true }
            }
        }
    }
    finally {
        if (-not $held) { $mutex.Dispose() }
    }

    if (-not $held) { throw ("다른 창의 {0} 작업이 {1}초 넘게 끝나지 않아 중단합니다." -f $Name, $TimeoutSec) }

    $mutex
}

function Exit-FileLock {
    # fnc-ignore
    # Enter-FileLock으로 잡은 잠금을 푼다.
    param([System.Threading.Mutex]$Lock)

    if (-not $Lock) { return }

    try { $Lock.ReleaseMutex() } finally { $Lock.Dispose() }
}

function Get-PSReadLineHistoryMutexName {
    # fnc-ignore
    # PSReadLine이 히스토리 파일에 쓸 때 잡는 Mutex 이름. 같은 이름을 잡아야 다른 pane의 기록과 순서가 맞는다.
    # 내부 메서드라 PSReadLine이 없거나 바뀌었으면 빈 문자열(호출한 쪽은 자기 잠금만 쓴다).
    try {
        $flags = [Reflection.BindingFlags]'NonPublic,Static,Instance'
        $type = [Microsoft.PowerShell.PSConsoleReadLine]
        $singleton = $type.GetField('_singleton', $flags).GetValue($null)
        [string]$type.GetMethod('GetHistorySaveFileMutexName', $flags).Invoke($singleton, @())
    }
    catch { '' }
}

#########################################################
# 여러 pane 동시 실행 대비 (파일 잠금) 영역 End
#########################################################


#########################################################
# 명령 히스토리 관리 영역 Start
#########################################################

function open-his
{
    # 명령 히스토리 파일을 VSCode로 연다.
    code "$his_file"
}

function his-all
{
    # 히스토리 파일에 쌓인 전체 명령을 화면에 모두 출력한다. (현재 창 기록만 보려면 his = Get-History)
    if (-not (Test-Path -LiteralPath $his_file)) {
        Write-Host ("히스토리 파일이 없습니다: {0}" -f $his_file) -ForegroundColor Yellow
        return
    }

    Get-Content -LiteralPath $his_file
}

function compact-his {
    # 히스토리 파일에서 빈 줄과 중복 명령을 제거한다(최근 항목 유지, .bak 백업).
    $path = "$his_file"

    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host "history 파일이 없습니다."
        return
    }

    # 다른 pane의 PSReadLine이 읽고 고치는 사이에 명령을 덧붙이면 그 줄이 사라지므로, PSReadLine과 같은 잠금을 잡고 한다.
    $mutexName = Get-PSReadLineHistoryMutexName
    $lock = if ($mutexName) { Enter-FileLock 'history' -MutexName $mutexName } else { Enter-FileLock 'history' }

    try {
        # 한 줄뿐이면 Get-Content가 문자열 하나를 돌려줘 $lines[$i]가 글자가 되므로 배열로 받는다.
        $lines = @(Get-Content -LiteralPath $path)
        $seen = New-Object 'System.Collections.Generic.HashSet[string]'
        $result = New-Object 'System.Collections.Generic.List[string]'

        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            $line = $lines[$i]

            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }

            if ($seen.Add($line)) {
                $result.Add($line)
            }
        }

        # [array]::Reverse($result)는 List를 배열 사본으로 바꿔 사본만 뒤집으므로(원본은 최신이 맨 위로 저장됨) List 자신의 Reverse를 쓴다.
        $result.Reverse()

        Copy-Item -LiteralPath $path -Destination ($path + ".bak") -Force
        Set-Content -LiteralPath $path -Value $result -Encoding utf8
    }
    finally {
        Exit-FileLock $lock
    }

    Write-Host ("history 정리 완료: {0} -> {1}" -f $lines.Count, $result.Count) -ForegroundColor Green
    Write-Host ("backup: {0}.bak" -f $path) -ForegroundColor DarkCyan
}

#########################################################
# 명령 히스토리 관리 영역 End
#########################################################


#########################################################
# 일반 유틸리티 영역 Start
#########################################################

function ll # lsd -al
{
    param (
        [string]$Path = (Get-Location)
    )

    ECHO "PATH : $Path" 
    lsd -alg $Path
}

function lt # lsd -- tree
{
    param (
        [string]$Path = (Get-Location)
    )
    
    ECHO "PATH : $Path" 
    lsd --tree $Path
}

function which # get binary path
{
    param(
        [String] $command
    )
    Get-Command -Name $command -ErrorAction SilentlyContinue 
}

function path # echo enc path
{
    $env:Path.Split(";")
}

function down  # change directory downloads
{ 
    cd $Home/Downloads
}

#########################################################
# 일반 유틸리티 영역 End
#########################################################


#########################################################
# Git 단축 명령 영역 Start
#########################################################

function gs
{
    # git status
    git status
}

function gl
{
    # git pull
    git pull
}

function gp
{
    # git push
    git push
}

function gf
{
    # git fetch
    git fetch
}

#########################################################
# Git 단축 명령 영역 End
#########################################################


#########################################################
# 프로필 개발 도구 영역 Start
#########################################################

function Show-MyPalette {
    # 터미널/프롬프트에서 쓰는 색상 팔레트를 견본으로 출력한다.
    $esc = [char]27

    function Convert-HexToRgb {
        # fnc-ignore
        param([string]$Hex)
        $h = $Hex.Trim()
        if ($h.StartsWith('#')) { $h = $h.Substring(1) }
        [int]$r = [Convert]::ToInt32($h.Substring(0,2),16)
        [int]$g = [Convert]::ToInt32($h.Substring(2,2),16)
        [int]$b = [Convert]::ToInt32($h.Substring(4,2),16)
        return [pscustomobject]@{ R = $r; G = $g; B = $b }
    }

    function Convert-RgbToHex {
        # fnc-ignore
        param([int]$R, [int]$G, [int]$B)
        return ('#{0:X2}{1:X2}{2:X2}' -f $R,$G,$B)
    }

    function New-Tone {
        # fnc-ignore
        param(
            [string]$Hex,
            [double]$Factor,
            [string]$Suffix
        )
        $rgb = Convert-HexToRgb $Hex
        $r = [math]::Min([math]::Max([int]([math]::Round($rgb.R * $Factor)), 0), 255)
        $g = [math]::Min([math]::Max([int]([math]::Round($rgb.G * $Factor)), 0), 255)
        $b = [math]::Min([math]::Max([int]([math]::Round($rgb.B * $Factor)), 0), 255)
        $newHex = Convert-RgbToHex -R $r -G $g -B $b
        return [pscustomobject]@{
            Name = $Suffix
            Hex  = $newHex
        }
    }

    function Show-ColorRow {
        # fnc-ignore
        param(
            [string]$Title,
            [array]$Colors
        )

        $esc = [char]27
        Write-Host ""
        Write-Host "=== $Title ==="
        foreach ($c in $Colors) {
            $rgb = Convert-HexToRgb $c.Hex
            $R = $rgb.R; $G = $rgb.G; $B = $rgb.B
            $bg    = "$esc[48;2;${R};${G};${B}m"
            $reset = "$esc[0m"
            $name = $c.Name.PadRight(18)
            Write-Host ("{0}  {1}{2}  {3}" -f $bg, $reset, $name, $c.Hex)
        }
        Write-Host ""
    }

    # 1) Flat Remix 기본 팔레트
    $baseColors = @(
        @{ Name = "background";          Hex = "#1E1E1E" },
        @{ Name = "black";               Hex = "#232323" },
        @{ Name = "blue";                Hex = "#008DF8" },
        @{ Name = "brightBlack";         Hex = "#444444" },
        @{ Name = "brightBlue";          Hex = "#0092FF" },
        @{ Name = "brightCyan";          Hex = "#67FFF0" },
        @{ Name = "brightGreen";         Hex = "#9AFF87" },
        @{ Name = "brightPurple";        Hex = "#D19BFF" },
        @{ Name = "brightRed";           Hex = "#FF2740" },
        @{ Name = "brightWhite";         Hex = "#FFFFFF" },
        @{ Name = "brightYellow";        Hex = "#FFD242" },
        @{ Name = "cursorColor";         Hex = "#D41919" },
        @{ Name = "cyan";                Hex = "#00D8EB" },
        @{ Name = "foreground";          Hex = "#FFFFFF" },
        @{ Name = "green";               Hex = "#1A921C" },
        @{ Name = "purple";              Hex = "#B06CF5" },
        @{ Name = "red";                 Hex = "#FF000F" },
        @{ Name = "selectionBackground"; Hex = "#97A39D" },
        @{ Name = "white";               Hex = "#FFFFFF" },
        @{ Name = "yellow";              Hex = "#FFB900" }
    )

    # 2) 프롬프트에서 쓰는 악센트 색 + light/dark 변형을 Extra에 합치기
    $accentBase = @(
        @{ Name = "tagAccent"; Hex = "#17D7A0" },
        @{ Name = "memIcon";   Hex = "#83769C" },
        @{ Name = "cpuIcon";   Hex = "#33658A" }
    )

    $extraColors = @()

    foreach ($a in $accentBase) {
        # 기본 accent
        $extraColors += @{ Name = $a.Name; Hex = $a.Hex }
        # light/dark 톤
        $extraColors += New-Tone -Hex $a.Hex -Factor 1.2 -Suffix ("{0}_light" -f $a.Name)
        $extraColors += New-Tone -Hex $a.Hex -Factor 0.7 -Suffix ("{0}_dark"  -f $a.Name)
    }

    # 3) 추천 추가 색상들 
    $extraColors += @(
        @{ Name = "softFg";        Hex = "#C7CCD1" },
        @{ Name = "midBorder";     Hex = "#5C6773" },
        @{ Name = "hoverAccent";   Hex = "#7E8BA3" },
        @{ Name = "disabledText";  Hex = "#6B6B6B" },

        @{ Name = "accentBlue1";   Hex = "#3A86FF" },
        @{ Name = "accentBlue2";   Hex = "#4CC9F0" },
        @{ Name = "tealDeep";      Hex = "#2EC4B6" },
        @{ Name = "navyDeep";      Hex = "#264653" },

        @{ Name = "softOrange";    Hex = "#FF9E64" },
        @{ Name = "softRed";       Hex = "#FF6B6B" },
        @{ Name = "magenta";       Hex = "#FF79C6" },
        @{ Name = "violet";        Hex = "#B388FF" },

        @{ Name = "softBg";        Hex = "#252733" },  
        @{ Name = "softBgAlt";     Hex = "#2B3040" },  
        @{ Name = "panelBorder";   Hex = "#4B5563" },  
        @{ Name = "lineHighlight"; Hex = "#31364A" },  

        @{ Name = "statusGreen";   Hex = "#3DD68C" },  
        @{ Name = "statusYellow";  Hex = "#F6C453" },  
        @{ Name = "statusRed";     Hex = "#F75C7E" },  
        @{ Name = "statusBlue";    Hex = "#2F9BFF" },  

        @{ Name = "tagPink";       Hex = "#FF8EC7" },  
        @{ Name = "tagPinkDark";   Hex = "#D75A9C" },  
        @{ Name = "royalPurple";   Hex = "#6C4AB6" },  
        @{ Name = "indigo";        Hex = "#4953C4" },  

        @{ Name = "softCyan";      Hex = "#7FE7FF" },  
        @{ Name = "deepCyan";      Hex = "#008B9E" },  
        @{ Name = "mint";          Hex = "#9CF6E0" },  
        @{ Name = "deepMint";      Hex = "#0F9F8C" },  

        @{ Name = "warningOrange"; Hex = "#FFB347" },  
        @{ Name = "accentGold";    Hex = "#E9C46A" },  
        @{ Name = "graphLine1";    Hex = "#A3B9FF" },  
        @{ Name = "graphLine2";    Hex = "#89F0FF" },  

        @{ Name = "softPink";      Hex = "#FFB3D9" },  
        @{ Name = "deepPink";      Hex = "#E05297" },  
        @{ Name = "consoleBgAlt";  Hex = "#1F2430" },  
        @{ Name = "mutedBlue";     Hex = "#5C7CFA" },  
        @{ Name = "mutedTeal";     Hex = "#3CB9A4" },  
        @{ Name = "softLime";      Hex = "#B8F28D" },  
        @{ Name = "errorBg";       Hex = "#4A1F2F" },  
        @{ Name = "successBg";     Hex = "#123E3A" },  
        @{ Name = "infoBg";        Hex = "#102A43" },  
        @{ Name = "badgeBg";       Hex = "#3D3B5C" },  
            
        @{ Name = "mintLight";      Hex = "#9CF6E0" },
        @{ Name = "mintSoft";       Hex = "#B9FBC0" },
        @{ Name = "mintPale";       Hex = "#D8FFF4" },
        @{ Name = "tealSoft";       Hex = "#7FE7D6" },
        @{ Name = "tealDeep";       Hex = "#2EC4B6" },

        @{ Name = "cyanSoft";       Hex = "#89F0FF" },
        @{ Name = "skySoft";        Hex = "#BDE0FE" },
        @{ Name = "blueAccent";     Hex = "#3A86FF" },
        @{ Name = "navyDark";       Hex = "#102A43" },
        @{ Name = "blueGray";       Hex = "#5C6773" },

        @{ Name = "lavenderSoft";   Hex = "#CDB4DB" },
        @{ Name = "violetSoft";     Hex = "#B388FF" },
        @{ Name = "purpleDeep";     Hex = "#6C4AB6" },
        @{ Name = "badgePurple";    Hex = "#3D3B5C" },

        @{ Name = "roseSoft";       Hex = "#F7A8B8" },
        @{ Name = "pinkSoft";       Hex = "#FFB3D9" },
        @{ Name = "coralSoft";      Hex = "#FFB4A2" },
        @{ Name = "salmonSoft";     Hex = "#FF8A8A" },

        @{ Name = "yellowSoft";     Hex = "#FFF3B0" },
        @{ Name = "goldSoft";       Hex = "#E9C46A" },
        @{ Name = "amberSoft";      Hex = "#F6C453" },
        @{ Name = "orangeSoft";     Hex = "#FFB347" },

        @{ Name = "bgDeepMint";     Hex = "#123E3A" },
        @{ Name = "bgTealDark";     Hex = "#0B2E33" },
        @{ Name = "bgNavyDark";     Hex = "#102A43" },
        @{ Name = "bgPanelDark";    Hex = "#1F2430" },
        @{ Name = "borderMintDark"; Hex = "#256D63" }
    )

    Show-ColorRow -Title "Flat Remix base palette" -Colors $baseColors
    Show-ColorRow -Title "Extra matching colors"   -Colors $extraColors

    Write-Host "$esc[0m"
}

function fnc {
    # PROFILE에 정의된 함수 목록을 프로필 영역별로 묶어 설명과 함께 출력한다. (fnc <함수명>: 해당 함수만 표시)
    param([string]$Name)

    $tokens = $null
    $errors = $null

    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $PROFILE,
        [ref]$tokens,
        [ref]$errors
    )

    if ($errors.Count -gt 0) {
        Write-Error "PROFILE 파싱 중 오류가 발생했습니다."
        return
    }

    $functions = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
    }, $true)

    $comments = @($tokens | Where-Object {
        $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment
    })

    # 프로필의 영역 배너 주석에서 섹션 제목과 시작 위치를 읽는다.
    $sections = @(foreach ($c in $comments) {
        if ($c.Text -match '^#+\s*(.+?)\s+영역 Start\b') {
            [pscustomobject]@{
                Title  = $matches[1]
                Offset = $c.Extent.StartOffset
            }
        }
    })

    $items = foreach ($func in $functions) {
        $start = $func.Extent.StartOffset
        $end   = $func.Extent.EndOffset

        # 본문에서 코드가 시작되는 지점(param 블록 또는 첫 문장)을 찾는다.
        $body = $func.Body
        $codeOffsets = @(
            if ($body.ParamBlock) { $body.ParamBlock.Extent.StartOffset }
            foreach ($block in @($body.BeginBlock, $body.ProcessBlock, $body.EndBlock)) {
                if ($block -and $block.Statements.Count -gt 0) {
                    $block.Statements[0].Extent.StartOffset
                }
            }
        )
        $firstCode = if ($codeOffsets.Count -gt 0) {
            ($codeOffsets | Measure-Object -Minimum).Minimum
        }
        else {
            $end
        }

        # 함수 선언 줄 끝의 주석 또는 본문 첫 코드 앞의 첫 주석을 설명으로 사용한다.
        $head = $comments | Where-Object {
            $_.Extent.StartOffset -ge $start -and
            $_.Extent.EndOffset -le $firstCode
        } | Select-Object -First 1

        $text = if ($head) { ($head.Text -replace '^#+\s*', '').Trim() } else { '' }

        # 첫 줄 주석이 fnc-ignore면 목록에서 제외한다.
        if ($text -match '(?i)^fnc-ignore\b') {
            continue
        }

        # 설명이 "alias-fn:"으로 시작하면 다른 함수를 편하게 쓰기 위한 래퍼 함수로 표시한다.
        # 이런 함수는 소속 영역 대신 alias-function 묶음으로 모아서 보여준다.
        $isAliasFn = $false
        if ($text -match '(?i)^alias-fn\s*:\s*(.*)$') {
            $isAliasFn = $true
            $text = $matches[1].Trim()
        }

        [pscustomobject]@{
            Name        = $func.Name
            Description = $text
            Offset      = $start
            AliasFn     = $isAliasFn
        }
    }

    # 같은 이름은 첫 정의만 남기고, 프로필에 적힌 순서(오프셋순)를 유지한다.
    $seen = @{}
    $items = @($items | Sort-Object Offset | Where-Object {
        if ($seen.ContainsKey($_.Name)) { return $false }
        $seen[$_.Name] = $true
        return $true
    })

    # 함수 이름이 지정되면 해당 함수만 남긴다. 없는 이름이면 에러 표시 후 전체 목록으로 진행한다.
    if ($Name) {
        $matched = @($items | Where-Object { $_.Name -eq $Name })
        if ($matched.Count -gt 0) {
            $items = $matched
        }
        else {
            Write-Error "'$Name' 함수 이름이 없습니다. 전체 목록을 출력합니다."
        }
    }

    if ($items.Count -eq 0) {
        Write-Host "표시할 함수가 없습니다."
        return
    }

    Write-Host ("Functions in PROFILE ({0})" -f $items.Count) -ForegroundColor Cyan

    $nameWidth = ($items | ForEach-Object { $_.Name.Length } | Measure-Object -Maximum).Maximum

    $index = 1
    $currentSection = $null

    # alias-fn 래퍼는 소속 영역에서 빼서 alias-function 묶음으로 목록 마지막에 모아 보여준다.
    $ordered = @($items | Where-Object { -not $_.AliasFn }) + @($items | Where-Object { $_.AliasFn })

    foreach ($item in $ordered) {
        # 함수 시작 위치보다 앞에 있는 마지막 영역 배너가 소속 영역이다.
        $section = if ($item.AliasFn) {
            'alias-function'
        }
        else {
            ($sections | Where-Object { $_.Offset -lt $item.Offset } | Select-Object -Last 1).Title
        }
        if (-not $section) { $section = '기타' }

        if (($sections.Count -gt 0 -or $item.AliasFn) -and $section -ne $currentSection) {
            $currentSection = $section
            Write-Host ""
            Write-Host ("[ {0} ]" -f $section) -ForegroundColor Yellow
        }

        Write-Host ("{0,2}. {1}" -f $index, $item.Name.PadRight($nameWidth)) -NoNewline
        if ($item.Description) {
            Write-Host ("  # {0}" -f $item.Description) -ForegroundColor DarkCyan
        }
        else {
            Write-Host ""
        }
        $index++
    }
}

#########################################################
# 프로필 개발 도구 영역 End
#########################################################


#########################################################
# SSH 서버 선택 / 접속 영역 Start
#########################################################

# --- 내부 헬퍼 ---

# 선택기 상세 캐시: 별칭별 ssh -G/DNS 조회 결과를 세션 동안 재사용한다.
$script:SshPickerDetailCache = @{}

function Expand-UserPath {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if ($Path -eq '~') {
        return $HOME
    }

    if ($Path.StartsWith('~/') -or $Path.StartsWith('~\')) {
        return Join-Path $HOME $Path.Substring(2)
    }

    return $Path
}

function Split-SshTokens {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $result = New-Object System.Collections.Generic.List[string]
    $matches = [regex]::Matches($Text, '("(?:[^"\\]|\\.)*"|''(?:[^''\\]|\\.)*''|\S+)')

    foreach ($m in $matches) {
        $value = $m.Value.Trim()

        if (
            ($value.StartsWith('"') -and $value.EndsWith('"')) -or
            ($value.StartsWith("'") -and $value.EndsWith("'"))
        ) {
            if ($value.Length -ge 2) {
                $value = $value.Substring(1, $value.Length - 2)
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($value)) {
            [void]$result.Add($value)
        }
    }

    return $result
}

function Get-SshAliasesFromConfigFile {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [hashtable]$Visited
    )

    $items = New-Object System.Collections.Generic.List[object]

    $expanded = Expand-UserPath $Path
    try {
        $resolved = [System.IO.Path]::GetFullPath($expanded)
    }
    catch {
        $resolved = $expanded
    }

    if ($Visited.ContainsKey($resolved)) {
        return $items
    }

    $Visited[$resolved] = $true

    if (-not (Test-Path -LiteralPath $resolved)) {
        return $items
    }

    $dir = Split-Path -Parent $resolved
    $lines = [System.IO.File]::ReadAllLines($resolved)

    foreach ($line in $lines) {
        $trim = $line.Trim()

        if ([string]::IsNullOrWhiteSpace($trim)) {
            continue
        }

        if ($trim.StartsWith('#')) {
            continue
        }

        if ($trim -match '^(?i)include\s+(.+)$') {
            $patterns = Split-SshTokens $matches[1]

            foreach ($pattern in $patterns) {
                $includePath = Expand-UserPath $pattern

                if (-not [System.IO.Path]::IsPathRooted($includePath)) {
                    $includePath = Join-Path $dir $includePath
                }

                $matchedFiles = Get-ChildItem -Path $includePath -File -ErrorAction SilentlyContinue
                foreach ($file in $matchedFiles) {
                    $childItems = Get-SshAliasesFromConfigFile -Path $file.FullName -Visited $Visited
                    foreach ($child in $childItems) {
                        [void]$items.Add($child)
                    }
                }
            }

            continue
        }

        if ($trim -match '^(?i)host\s+(.+)$') {
            $tokens = Split-SshTokens $matches[1]

            foreach ($token in $tokens) {
                if ($token.StartsWith('!')) {
                    continue
                }

                if ($token.IndexOfAny([char[]]'*?') -ge 0) {
                    continue
                }

                [void]$items.Add([pscustomobject]@{
                    Alias  = $token
                    Source = $resolved
                })
            }
        }
    }

    return $items
}

function Get-SshMapValue {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Map,

        [Parameter(Mandatory = $true)]
        [string]$Key,

        [string]$Default = ''
    )

    if (-not $Map.ContainsKey($Key)) {
        return $Default
    }

    $value = $Map[$Key]

    if ($value -is [System.Array]) {
        return ($value -join ', ')
    }

    return [string]$value
}

function Resolve-HostToIp {
    # fnc-ignore
    param(
        [string]$HostName
    )

    if ([string]::IsNullOrWhiteSpace($HostName)) {
        return ''
    }

    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($HostName, [ref]$parsed)) {
        return $parsed.IPAddressToString
    }

    try {
        $addresses = [System.Net.Dns]::GetHostAddresses($HostName)

        $ipv4 = $addresses | Where-Object {
            $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
        }

        if ($ipv4 -and $ipv4.Count -gt 0) {
            return $ipv4[0].IPAddressToString
        }

        if ($addresses -and $addresses.Count -gt 0) {
            return $addresses[0].IPAddressToString
        }
    }
    catch {
    }

    return ''
}

function Get-SshEffectiveConfig {
    # fnc-ignore
    # 기본은 ssh -G(로컬 config 해석)만 수행한다. DNS 조회는 blocking이 길 수 있어
    # -ResolveIp를 준 경우에만 한다. HostName이 IP 리터럴이면 조회 없이 바로 채운다.
    # IpResolved: IP 확인을 시도했는지(성공/실패 무관) 여부. picker 표시 문구 구분용.
    param(
        [Parameter(Mandatory = $true)]
        [string]$Alias,

        [switch]$ResolveIp
    )

    $output = & ssh -G $Alias 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $output) {
        return [pscustomobject]@{
            Alias        = $Alias
            HostName     = $Alias
            IP           = ''
            IpResolved   = [bool]$ResolveIp
            Port         = '22'
            User         = ''
            IdentityFile = ''
            ProxyJump    = ''
        }
    }

    $map = @{}

    foreach ($line in $output) {
        if ($line -match '^\s*(\S+)\s+(.*)\s*$') {
            $key = $matches[1].ToLowerInvariant()
            $val = $matches[2].Trim()

            if ($map.ContainsKey($key)) {
                if ($map[$key] -is [System.Array]) {
                    $map[$key] += $val
                }
                else {
                    $map[$key] = @($map[$key], $val)
                }
            }
            else {
                $map[$key] = $val
            }
        }
    }

    $hostName = Get-SshMapValue -Map $map -Key 'hostname' -Default $Alias
    $port = Get-SshMapValue -Map $map -Key 'port' -Default '22'
    $user = Get-SshMapValue -Map $map -Key 'user' -Default ''
    $identityFile = Get-SshMapValue -Map $map -Key 'identityfile' -Default ''
    $proxyJump = Get-SshMapValue -Map $map -Key 'proxyjump' -Default ''

    $ip = ''
    $ipResolved = $false
    $parsedIp = $null

    if ([System.Net.IPAddress]::TryParse($hostName, [ref]$parsedIp)) {
        $ip = $parsedIp.IPAddressToString
        $ipResolved = $true
    }
    elseif ($ResolveIp) {
        $ip = Resolve-HostToIp $hostName
        $ipResolved = $true
    }

    return [pscustomobject]@{
        Alias        = $Alias
        HostName     = $hostName
        IP           = $ip
        IpResolved   = $ipResolved
        Port         = $port
        User         = $user
        IdentityFile = $identityFile
        ProxyJump    = $proxyJump
    }
}

function Get-SshDetailCached {
    # fnc-ignore
    # picker 탐색 중에는 -ResolveIp 없이 호출해 DNS 대기를 피하고,
    # 서버를 확정(Enter/직접 지정)한 시점에만 -ResolveIp로 IP를 채워 캐시를 승격한다.
    param(
        [Parameter(Mandatory = $true)]
        [string]$Alias,

        [switch]$ResolveIp
    )

    $key = $Alias.ToLowerInvariant()

    if (-not $script:SshPickerDetailCache.ContainsKey($key)) {
        $script:SshPickerDetailCache[$key] = Get-SshEffectiveConfig -Alias $Alias -ResolveIp:$ResolveIp
    }
    elseif ($ResolveIp -and -not $script:SshPickerDetailCache[$key].IpResolved) {
        $script:SshPickerDetailCache[$key] = Get-SshEffectiveConfig -Alias $Alias -ResolveIp
    }

    return $script:SshPickerDetailCache[$key]
}

function Set-SshSelectionVars {
    # fnc-ignore
    # -Prefix 'SV'(기본)/'DST' — 같은 로직으로 해당 계열 변수($SV*/$DST*)와 OMP_* env를 설정한다.
    param(
        [Parameter(Mandatory = $true)]
        [object]$Entry,

        [ValidateSet('SV', 'DST')]
        [string]$Prefix = 'SV'
    )

    # 서버가 바뀌면 이전 서버 기준의 작업 디렉터리($SVDIR)는 의미가 없으므로 함께 해제한다.
    if ($Prefix -eq 'SV') {
        Remove-Variable 'SVDIR' -Scope Global -ErrorAction SilentlyContinue
        Remove-Item 'Env:OMP_SVDIR' -ErrorAction SilentlyContinue
    }

    # 선택 확정 시점이므로 여기서만 IP를 실제로 조회한다 (picker 탐색 중에는 조회 안 함).
    $detail = Get-SshDetailCached -Alias $Entry.Alias -ResolveIp

    # 선택한 ssh Host 별칭
    Set-Variable -Name $Prefix -Value $Entry.Alias -Scope Global
    Set-Variable -Name "${Prefix}PORT" -Value ([int]$detail.Port) -Scope Global
    Set-Item -Path "Env:OMP_${Prefix}" -Value $Entry.Alias
    Set-Item -Path "Env:OMP_${Prefix}PORT" -Value ([string][int]$detail.Port)

    # 작업 서버를 고르면 탭 제목도 그 이름으로 맞춘다 (tt/tb로 직접 정한 제목은 그대로 둔다).
    if ($Prefix -eq 'SV') { Set-SvAutoTitle -Title $Entry.Alias }

    # ssh -G가 알려주는 접속 계정(User). config에 User가 없으면 로컬 계정명이 온다.
    if ([string]::IsNullOrWhiteSpace($detail.User)) {
        Remove-Variable "${Prefix}ID" -Scope Global -ErrorAction SilentlyContinue
        Remove-Item "Env:OMP_${Prefix}ID" -ErrorAction SilentlyContinue
    }
    else {
        Set-Variable -Name "${Prefix}ID" -Value $detail.User -Scope Global
        Set-Item -Path "Env:OMP_${Prefix}ID" -Value $detail.User
    }

    # ssh -G 결과의 HostName을 실제 IP로 변환한 값만 해당 계열 IP 변수에 저장한다.
    # IP 확인에 실패하면 이전 서버의 값이 남지 않도록 제거한다.
    if ([string]::IsNullOrWhiteSpace($detail.IP)) {
        Remove-Variable "${Prefix}IP" -Scope Global -ErrorAction SilentlyContinue
        Remove-Item "Env:OMP_${Prefix}IP" -ErrorAction SilentlyContinue

        Show-SshSelectedScreen -Entry $Entry -Mode $Prefix
        Write-Warning ("원격 IP를 확인하지 못해 `${0}IP를 설정하지 않았습니다. HostName: {1}" -f $Prefix, $detail.HostName)
        return
    }

    Set-Variable -Name "${Prefix}IP" -Value $detail.IP -Scope Global
    Set-Item -Path "Env:OMP_${Prefix}IP" -Value $detail.IP

    Show-SshSelectedScreen -Entry $Entry -Mode $Prefix
    Write-Host ("변수 설정 완료: `${0}={1}, `${0}ID={2}, `${0}IP={3}, `${0}PORT={4}" -f $Prefix, $Entry.Alias, $detail.User, $detail.IP, [int]$detail.Port) -ForegroundColor Green
}

function Clear-SshSelectionVars {
    # fnc-ignore
    # -Prefix 'SV'(기본)/'DST' — 해당 계열 변수와 OMP_* env만 제거한다 (반대쪽 계열은 유지).
    param(
        [ValidateSet('SV', 'DST')]
        [string]$Prefix = 'SV'
    )

    # 원격 작업 디렉터리(DIR)는 SV 전용이라 SV 계열을 해제할 때만 함께 지운다.
    $suffixes = @('', 'ID', 'IP', 'PORT')
    if ($Prefix -eq 'SV') { $suffixes += 'DIR' }

    foreach ($suffix in $suffixes) {
        Remove-Variable "$Prefix$suffix" -Scope Global -ErrorAction SilentlyContinue
        Remove-Item "Env:OMP_$Prefix$suffix" -ErrorAction SilentlyContinue
    }

    # SV 이름으로 자동 지정했던 탭 제목은 SV와 함께 거둔다 (직접 정한 제목은 남긴다).
    if ($Prefix -eq 'SV') { Clear-SvAutoTitle }
}

function Set-SvAutoTitle {
    # fnc-ignore
    # 탭 제목을 자동으로 지정한다. 직접 정한 제목(tt/tb)이 있으면 건드리지 않는다.
    # 자동으로 넣은 제목인지는 $env:OMP_TITLE_AUTO로 구분한다 - 자동 제목만 다음 선택 때 다시 바뀐다.
    param([string]$Title)

    if (-not $env:WT_SESSION -or [string]::IsNullOrWhiteSpace($Title)) { return }
    if ($env:OMP_TITLE -and $env:OMP_TITLE_AUTO -ne '1') { return }

    $env:OMP_TITLE = $Title
    $env:OMP_TITLE_AUTO = '1'
    Write-TabTitleSequence $Title
}

function Clear-SvAutoTitle {
    # fnc-ignore
    # 자동으로 지정했던 탭 제목을 지운다 (WT가 프로필 이름으로 되돌린다). 직접 정한 제목이면 그대로 둔다.
    if ($env:OMP_TITLE_AUTO -ne '1') { return }

    Remove-Item 'Env:OMP_TITLE', 'Env:OMP_TITLE_AUTO' -ErrorAction SilentlyContinue
    if ($env:WT_SESSION) { Write-TabTitleSequence '' }
}

# --- 선택기 UI ---

function Reset-SshConsoleInput {
    # fnc-ignore
    # ssh/tssh를 Ctrl+C로 중단하면 콘솔 입력 모드(VT 입력 플래그)가 복원되지 않은 채 남아
    # 다음 picker에서 방향키가 ESC 시퀀스 조각으로 들어와 커서가 움직이지 않을 수 있다.
    # picker를 열기 전에 VT 입력 플래그를 끄고 남아 있는 입력 버퍼를 비운다.
    if (-not ('SshPicker.Native' -as [type])) {
        Add-Type -Namespace SshPicker -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)]
public static extern IntPtr GetStdHandle(int nStdHandle);

[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);

[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool FlushConsoleInputBuffer(IntPtr hConsoleHandle);
'@
    }

    $STD_INPUT_HANDLE = -10
    $ENABLE_VIRTUAL_TERMINAL_INPUT = 0x200

    $handle = [SshPicker.Native]::GetStdHandle($STD_INPUT_HANDLE)
    if ($handle -eq [IntPtr]::Zero -or $handle.ToInt64() -eq -1) {
        return
    }

    $mode = [uint32]0
    if (-not [SshPicker.Native]::GetConsoleMode($handle, [ref]$mode)) {
        return
    }

    $newMode = [uint32]($mode -band (-bnot $ENABLE_VIRTUAL_TERMINAL_INPUT))
    if ($newMode -ne $mode) {
        [void][SshPicker.Native]::SetConsoleMode($handle, $newMode)
    }

    [void][SshPicker.Native]::FlushConsoleInputBuffer($handle)
}

function Render-SshPicker {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Entries,

        [Parameter(Mandatory = $true)]
        [int]$Index,

        [string]$Mode = 'SV'
    )

    $detail = Get-SshDetailCached -Alias $Entries[$Index].Alias
    $total = $Entries.Count

    [Console]::Clear()

    $modeLabel = if ($Mode -eq 'DST') { ' [DST 대상]' } else { '' }
    Write-Host ("SSH Host Picker{0}  [{1}/{2}]" -f $modeLabel, ($Index + 1), $total) -ForegroundColor Cyan
    Write-Host "↑/↓ 이동  Ctrl+↑/↓ 3칸 이동  Enter 선택  Esc 취소" -ForegroundColor DarkCyan
    Write-Host ""

    $visibleCount = [Math]::Min(11, $total)
    $half = [Math]::Floor($visibleCount / 2)

    $start = [Math]::Max(0, $Index - $half)
    $end = [Math]::Min($total - 1, $start + $visibleCount - 1)

    if (($end - $start + 1) -lt $visibleCount) {
        $start = [Math]::Max(0, $end - $visibleCount + 1)
    }

    for ($i = $start; $i -le $end; $i++) {
        $item = $Entries[$i]
        $prefix = if ($i -eq $Index) { '>' } else { ' ' }
        $text = "{0} [{1,3}/{2}] {3}" -f $prefix, ($i + 1), $total, $item.Alias

        if ($i -eq $Index) {
            Write-Host $text -ForegroundColor Black -BackgroundColor DarkCyan
        }
        else {
            Write-Host $text
        }
    }

    Write-Host ""

    # 탐색 중에는 DNS를 조회하지 않으므로, HostName이 IP가 아니면 미조회 상태로 표시한다.
    $ipText = if (-not [string]::IsNullOrWhiteSpace($detail.IP)) { $detail.IP }
        elseif ($detail.IpResolved) { '<DNS 해석 실패>' }
        else { '(선택 시 조회)' }

    Write-Host "상세" -ForegroundColor Yellow
    Write-Host ("  Alias        : {0}" -f $detail.Alias)
    Write-Host ("  HostName     : {0}" -f $detail.HostName)
    Write-Host ("  IP           : {0}" -f $ipText)
    Write-Host ("  Port         : {0}" -f $detail.Port)
    Write-Host ("  User         : {0}" -f $detail.User)
    Write-Host ("  IdentityFile : {0}" -f $detail.IdentityFile)
    Write-Host ("  ProxyJump    : {0}" -f $detail.ProxyJump)
    Write-Host ("  Source       : {0}" -f $Entries[$Index].Source)
}

function Show-SshSelectedScreen {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [object]$Entry,

        [string]$Mode = 'SV'
    )

    $detail = Get-SshDetailCached -Alias $Entry.Alias

    [Console]::Clear()

    Write-Host ("SSH Selected{0}" -f $(if ($Mode -eq 'DST') { ' [DST 대상]' } else { '' })) -ForegroundColor Cyan
    Write-Host ""

    Write-Host "선택됨" -ForegroundColor Yellow
    Write-Host ("  Alias        : {0}" -f $detail.Alias)
    Write-Host ("  HostName     : {0}" -f $detail.HostName)
    Write-Host ("  IP           : {0}" -f $(if ([string]::IsNullOrWhiteSpace($detail.IP)) { "<DNS 해석 실패>" } else { $detail.IP }))
    Write-Host ("  Port         : {0}" -f $detail.Port)
    Write-Host ("  User         : {0}" -f $detail.User)
    Write-Host ("  IdentityFile : {0}" -f $detail.IdentityFile)
    Write-Host ("  ProxyJump    : {0}" -f $detail.ProxyJump)
    Write-Host ("  Source       : {0}" -f $Entry.Source)
    Write-Host ""
}

function Read-SshPickerKey {
    # fnc-ignore
    # sss-picker-v3: Esc 취소 및 Ctrl+Up/Down 3칸 이동 지원
    # 일반 ConsoleKey와 VT 입력(ESC [ A/B, ESC [ 1;5 A/B)을 모두 정규화한다.
    $first = [Console]::ReadKey($true)
    $firstKey = $first.Key.ToString()
    $isCtrl = ($first.Modifiers -band [ConsoleModifiers]::Control) -ne 0

    # VT 입력 모드에서는 ESC 문자가 Key=0(None)으로 들어올 수 있어 KeyChar로도 판별한다.
    if ($first.KeyChar -eq [char]27) {
        $firstKey = 'Escape'
    }

    switch ($firstKey) {
        'UpArrow' {
            if ($isCtrl) { return 'CtrlUpArrow' }
            return 'UpArrow'
        }
        'DownArrow' {
            if ($isCtrl) { return 'CtrlDownArrow' }
            return 'DownArrow'
        }
        'LeftArrow'  { return 'LeftArrow' }
        'RightArrow' { return 'RightArrow' }
        'Enter'      { return 'Enter' }
        'Escape'     { break }
        default      { return $firstKey }
    }

    # ENABLE_VIRTUAL_TERMINAL_INPUT 상태에서는 키가 ESC 시퀀스로 전달될 수 있다.
    $deadline = [DateTime]::UtcNow.AddMilliseconds(80)

    while (-not [Console]::KeyAvailable -and [DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 2
    }

    # 뒤따르는 문자가 없으면 사용자가 누른 실제 Esc 키다.
    if (-not [Console]::KeyAvailable) {
        return 'Escape'
    }

    $second = [Console]::ReadKey($true)

    if ($second.KeyChar -ne '[' -and $second.KeyChar -ne 'O') {
        return 'Escape'
    }

    $sequence = New-Object System.Text.StringBuilder
    [void]$sequence.Append([char]$second.KeyChar)
    $finalChar = $null
    $finalModifiers = [ConsoleModifiers]0
    $deadline = [DateTime]::UtcNow.AddMilliseconds(80)

    while ([DateTime]::UtcNow -lt $deadline) {
        if (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 2
            continue
        }

        $next = [Console]::ReadKey($true)
        $char = [char]$next.KeyChar
        [void]$sequence.Append($char)
        $deadline = [DateTime]::UtcNow.AddMilliseconds(80)

        if ($char -in @('A', 'B', 'C', 'D')) {
            $finalChar = $char
            $finalModifiers = $next.Modifiers
            break
        }
    }

    if ($null -eq $finalChar) {
        return 'Escape'
    }

    $sequenceText = $sequence.ToString()
    $isCtrlSequence = (($finalModifiers -band [ConsoleModifiers]::Control) -ne 0) -or ($sequenceText -match ';5[A-D]$')

    switch ($finalChar) {
        'A' {
            if ($isCtrlSequence) { return 'CtrlUpArrow' }
            return 'UpArrow'
        }
        'B' {
            if ($isCtrlSequence) { return 'CtrlDownArrow' }
            return 'DownArrow'
        }
        'C' { return 'RightArrow' }
        'D' { return 'LeftArrow' }
        default { return 'Escape' }
    }
}

# --- 사용자 명령 ---

function Set-SshHost {
    # ssh config의 Host를 선택해 $SV/$SVID/$SVIP/$SVPORT 변수를 설정한다. (축약: ss, -d: $DST 계열 설정 = sd)
    param(
        [Parameter(Position = 0)]
        [string]$Alias,

        [Alias('d')][switch]$Dst,

        [string]$ConfigPath = "$HOME/.ssh/config"
    )

    # -d(-Dst)면 rr 전송 대상인 DST 계열만, 아니면 SV 계열만 다룬다 (반대쪽 계열은 유지).
    $prefix = if ($Dst) { 'DST' } else { 'SV' }

    # 실행할 때마다 이전 선택값(해당 계열만)을 먼저 제거한다.
    # 새 서버를 선택하지 않고 중단(Esc, Ctrl+C, 오류)하면 기존 값이 남지 않는다.
    Clear-SshSelectionVars -Prefix $prefix

    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        throw "ssh 명령을 찾지 못했습니다. OpenSSH Client가 설치되어 있어야 합니다."
    }

    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        throw ("ssh config 파일이 없습니다: {0}" -f $ConfigPath)
    }

    $visited = @{}
    $rawEntries = Get-SshAliasesFromConfigFile -Path $ConfigPath -Visited $visited

    if (-not $rawEntries -or $rawEntries.Count -eq 0) {
        throw ("선택 가능한 Host 항목을 찾지 못했습니다. config 파일을 확인해 주세요: {0}" -f $ConfigPath)
    }

    $seen = @{}
    $entries = New-Object System.Collections.Generic.List[object]

    foreach ($entry in $rawEntries) {
        $key = $entry.Alias.ToLowerInvariant()

        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            [void]$entries.Add($entry)
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Alias)) {
        $matchedEntry = $entries | Where-Object {
            $_.Alias -ieq $Alias
        } | Select-Object -First 1

        if (-not $matchedEntry) {
            Write-Error ("ssh config에 정의된 Host를 찾지 못했습니다: {0}" -f $Alias)
            return
        }

        Set-SshSelectionVars -Entry $matchedEntry -Prefix $prefix
        return $true
    }

    # 직전 ssh/tssh가 Ctrl+C로 중단되며 콘솔 입력 모드가 깨졌을 수 있어 picker 전에 복구한다.
    Reset-SshConsoleInput

    $index = 0

    while ($true) {
        Render-SshPicker -Entries $entries.ToArray() -Index $index -Mode $prefix

        $pickerKey = Read-SshPickerKey
        switch ($pickerKey) {
            'UpArrow' {
                $index = [Math]::Max(0, $index - 1)
            }

            'CtrlUpArrow' {
                $index = [Math]::Max(0, $index - 3)
            }

            'DownArrow' {
                $index = [Math]::Min($entries.Count - 1, $index + 1)
            }

            'CtrlDownArrow' {
                $index = [Math]::Min($entries.Count - 1, $index + 3)
            }

            'Enter' {
                $selected = $entries[$index]
                Set-SshSelectionVars -Entry $selected -Prefix $prefix
                return $true
            }

            'Escape' {
                Write-Host ""
                Write-Host "취소했습니다." -ForegroundColor DarkYellow
                return $false
            }
        }
    }
}

function ss {
    # alias-fn: 원본 서버(SV)를 선택한다. (= set-sshhost, 접속은 c)
    param(
        [Parameter(Position = 0)]
        [string]$Alias
    )

    $null = Set-SshHost -Alias $Alias
}

function sd {
    # alias-fn: rr 전송 대상(DST) 서버를 선택한다. (= set-sshhost -d)
    param(
        [Parameter(Position = 0)]
        [string]$Alias
    )

    $null = Set-SshHost -Dst -Alias $Alias
}

function sb {
    # alias-fn: 원본 서버(SV)와 rr 전송 대상(DST)을 한 번에 선택한다. (= ss <SV> + sd <DST>)
    param(
        [Parameter(Position = 0)]
        [string]$Source,

        [Parameter(Position = 1)]
        [string]$Dest
    )

    # 생략한 쪽은 ss/sd처럼 목록에서 고른다. SV 선택이 실패·취소되면($true가 아니면) DST는 건드리지 않는다.
    if (-not (@(Set-SshHost -Alias $Source) -contains $true)) { return }
    $null = Set-SshHost -Dst -Alias $Dest
}

# ss/sd/sb/set-sshhost 별칭 자동완성: ssh config의 Host 목록을 후보로 보여준다. (config 파싱만, 네트워크 조회 없음)
# 같은 로직을 여러 명령·파라미터에 등록하려고 스크립트블록을 변수로 만든 뒤, 등록이 끝나면 변수는 지운다.
$sshHostAliasCompleter = {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $configPath = "$HOME/.ssh/config"

    if (-not (Test-Path -LiteralPath $configPath) -or
        -not (Get-Command Get-SshAliasesFromConfigFile -ErrorAction SilentlyContinue)) {
        return
    }

    $word = $wordToComplete.Trim("'`"")
    $visited = @{}
    $seen = @{}

    # picker와 같은 순서(config 기재 순) + 중복 제거로 후보를 만든다.
    foreach ($entry in Get-SshAliasesFromConfigFile -Path $configPath -Visited $visited) {
        $alias = $entry.Alias
        $key = $alias.ToLowerInvariant()

        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true

        if ($word -and -not $alias.StartsWith($word, [System.StringComparison]::OrdinalIgnoreCase)) { continue }

        $completionText = if ($alias -match '\s') { "'$alias'" } else { $alias }

        [System.Management.Automation.CompletionResult]::new(
            $completionText,
            $alias,
            [System.Management.Automation.CompletionResultType]::ParameterValue,
            $alias
        )
    }
}

Register-ArgumentCompleter -CommandName ss, sd, Set-SshHost -ParameterName Alias -ScriptBlock $sshHostAliasCompleter
Register-ArgumentCompleter -CommandName sb -ParameterName Source -ScriptBlock $sshHostAliasCompleter
Register-ArgumentCompleter -CommandName sb -ParameterName Dest -ScriptBlock $sshHostAliasCompleter
Remove-Variable -Name sshHostAliasCompleter

function ssh-con {
    # 선택된 $SV 서버에 ssh로 접속한다. 인자 없으면 원격 TMOUT 해제, 인자는 ssh에 그대로 전달. (alias: c)
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Args
    )

    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Write-Error "ssh 명령을 찾지 못했습니다. OpenSSH Client가 설치되어 있어야 합니다."
        return
    }

    if (-not (Get-Variable SV -Scope Global -ErrorAction SilentlyContinue) -or
        [string]::IsNullOrWhiteSpace($global:SV)) {
        Write-Host "SV가 설정되지 않았습니다. 먼저 set-sshhost를 실행해 주세요." -ForegroundColor Yellow
        return
    }

    $configPath = "$HOME/.ssh/config"

    if ((Test-Path -LiteralPath $configPath) -and
        (Get-Command Get-SshAliasesFromConfigFile -ErrorAction SilentlyContinue)) {

        $visited = @{}
        $rawEntries = Get-SshAliasesFromConfigFile -Path $configPath -Visited $visited

        $aliases = $rawEntries |
            ForEach-Object { $_.Alias } |
            Sort-Object -Unique

        $matched = $aliases |
            Where-Object { $_ -ieq $global:SV } |
            Select-Object -First 1

        if (-not $matched) {
            Write-Host ("현재 SV '{0}' 는 ssh config에 정의되어 있지 않습니다." -f $global:SV) -ForegroundColor Yellow
            Write-Host "먼저 set-sshhost를 다시 실행해 주세요." -ForegroundColor Yellow
            return
        }
    }

    # 인자 없이 접속하면 원격 로그인 셸에서 TMOUT을 풀고 대화형 셸을 연다 (~/.ssh/config의 RemoteCommand 대신).
    # config에 RemoteCommand가 남아 있으면 명령과 함께 쓸 수 없다는 오류가 나므로 무효화한다. 인자를 주면 예전처럼 그대로 넘긴다.
    # $SVDIR(sw로 지정)이 있으면 그 디렉터리로 이동한 뒤 셸을 연다. 경로는 따옴표 없이 넘겨 ~가 원격에서 펼쳐진다 (공백 경로는 미지원).
    if (-not $Args) {
        $cdPart = ''
        if (-not [string]::IsNullOrWhiteSpace($global:SVDIR)) { $cdPart = "cd $($global:SVDIR); " }
        Write-Host ("connecting: ssh {0}  (TMOUT 해제{1})" -f $global:SV, $(if ($cdPart) { ", cd $global:SVDIR" })) -ForegroundColor Green
        & ssh -t -o RemoteCommand=none $global:SV ('exec $SHELL -lic ''unset TMOUT; ' + $cdPart + 'exec $SHELL -i''')
        return
    }

    Write-Host ("connecting: ssh {0}" -f $global:SV) -ForegroundColor Green
    & ssh $global:SV @Args
}

function clear-sv {
    # 선택된 SV 계열 변수($SV/$SVID/$SVIP/$SVPORT)를 해제한다. (-d: DST 계열만 해제, 축약: xs/xd)
    param([Alias('d')][switch]$Dst)

    if ($Dst) {
        Clear-SshSelectionVars -Prefix DST
        Write-Host "DST 정보 제거 완료" -ForegroundColor Yellow
        return
    }

    Clear-SshSelectionVars

    Write-Host "SV 정보 제거 완료" -ForegroundColor Yellow
}

function xs {
    # alias-fn: 선택된 SV 계열 변수를 해제한다. (= clear-sv)
    clear-sv
}

function xd {
    # alias-fn: 선택된 DST 계열 변수를 해제한다. (= clear-sv -d)
    clear-sv -d
}

function ping-test {
    # 선택된 $SVIP로 ping.exe -t를 계속 보낸다 (출력이 계속 쌓인다). 상태만 보려면 p(ping-watch).
    $svipVar = Get-Variable SVIP -Scope Global -ErrorAction SilentlyContinue

    if (-not $svipVar -or [string]::IsNullOrWhiteSpace($global:SVIP)) {
        Write-Error "SVIP가 설정되어 있지 않습니다. 먼저 ss로 서버를 선택해 주세요."
        return
    }

    $parsedIp = $null
    if (-not [System.Net.IPAddress]::TryParse($global:SVIP, [ref]$parsedIp)) {
        Write-Error ("SVIP 값이 올바른 IP 형식이 아닙니다: {0}" -f $global:SVIP)
        return
    }

    & ping.exe -t $parsedIp.IPAddressToString
}

function Test-PingOnce {
    # fnc-ignore
    # ping 1회. 응답이면 Ok=$true와 왕복시간(ms)을 돌려준다. (ping-watch 전용 - 시험 때 이 함수만 바꿔 끼운다)
    param(
        [string]$Target,
        [int]$TimeoutMs = 1000
    )

    try {
        $ping = [System.Net.NetworkInformation.Ping]::new()
        try {
            $reply = $ping.Send($Target, $TimeoutMs)
        }
        finally {
            $ping.Dispose()
        }
    }
    catch {
        # 이름을 못 찾거나 네트워크가 없는 경우도 '응답 없음'으로 본다.
        return @{ Ok = $false; Ms = 0 }
    }

    if ($reply.Status -eq 'Success') {
        return @{ Ok = $true; Ms = [int]$reply.RoundtripTime }
    }

    return @{ Ok = $false; Ms = 0 }
}

function Format-PingDuration {
    # fnc-ignore
    # 초를 "1시간 03분 / 2분 05초 / 12초" 형태로 짧게 표시한다. (ping-watch 표시용)
    param([double]$Seconds)

    $total = [int][Math]::Round($Seconds)

    if ($total -ge 3600) { return ("{0}시간 {1:d2}분" -f [int]($total / 3600), [int](($total % 3600) / 60)) }
    if ($total -ge 60) { return ("{0}분 {1:d2}초" -f [int]($total / 60), ($total % 60)) }
    return ("{0}초" -f $total)
}

function ping-watch {
    # 대상(기본 $SVIP)의 ping 상태를 한 줄에서 갱신하며 지켜본다. 상태가 바뀔 때만 줄을 남겨 재부팅 확인에 쓴다. (축약: p, 종료 Ctrl+C)
    param(
        [Parameter(Position = 0)]
        [string]$Target,

        [Alias('i')][int]$Interval = 1,
        [Alias('t')][int]$Timeout = 1000,
        [Alias('c')][int]$Count = 0
    )

    if ([string]::IsNullOrWhiteSpace($Target)) {
        if ([string]::IsNullOrWhiteSpace($global:SVIP)) {
            Write-Host "사용법: p [대상(IP/호스트명)] [-i 간격초] [-c 횟수]   (대상을 생략하면 선택된 SVIP - 먼저 ss로 서버 선택)" -ForegroundColor Yellow
            return
        }

        $Target = [string]$global:SVIP
    }

    $label = if ($global:SV -and $Target -eq [string]$global:SVIP) { "{0} ({1})" -f $global:SV, $Target } else { $Target }

    $esc = [char]27
    $green = "$esc[38;2;144;190;109m"
    $red = "$esc[38;2;255;39;64m"
    $gray = "$esc[38;2;141;153;174m"
    $reset = "$esc[0m"

    Write-Host ("[{0:HH:mm:ss}] 감시 시작  {1}  ·  {2}초 간격  ·  Ctrl+C 종료" -f (Get-Date), $label, $Interval) -ForegroundColor Cyan

    $state = $null            # $true=응답, $false=무응답 (첫 결과로 정해진다)
    $now = Get-Date
    $since = $now             # 현재 상태가 시작된 시각
    $startedAt = $now
    $streak = 0               # 현재 상태가 이어진 횟수
    $changes = 0
    $downTotal = 0.0
    $checks = 0

    # 갱신 줄은 [Console]::Write로 직접 쓰는데, 콘솔 기본 인코딩(CP949)에서는 ✖ 같은 문자가 ?로 깨진다.
    # 그래서 감시하는 동안만 UTF-8로 바꿔 쓰고 끝나면 되돌린다.
    $prevEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

    try {
        while ($true) {
            $result = Test-PingOnce -Target $Target -TimeoutMs $Timeout
            $ok = [bool]$result.Ok
            $checks++

            if ($null -eq $state -or $ok -ne $state) {
                $now = Get-Date
                $held = ($now - $since).TotalSeconds

                # 갱신 중인 줄을 지우고, 그 자리에 변화 기록만 남긴다 (이 줄만 화면에 쌓인다).
                [Console]::Write("`r$esc[K")

                if ($null -eq $state) {
                    $first = if ($ok) { "● 응답 {0}ms" -f $result.Ms } else { "✖ 응답 없음" }
                    Write-Host ("[{0:HH:mm:ss}] {1}" -f $now, $first) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
                }
                elseif ($ok) {
                    $downTotal += $held
                    $changes++
                    Write-Host ("[{0:HH:mm:ss}] ● 응답 재개 {1}ms  (응답 없음 {2} 지속)" -f $now, $result.Ms, (Format-PingDuration $held)) -ForegroundColor Green
                }
                else {
                    $changes++
                    Write-Host ("[{0:HH:mm:ss}] ✖ 응답 끊김  (응답 {1} 지속)" -f $now, (Format-PingDuration $held)) -ForegroundColor Red
                }

                $state = $ok
                $since = $now
                $streak = 0
            }

            $streak++
            $held = ((Get-Date) - $since).TotalSeconds
            $head = if ($ok) { "{0}● 응답 {1,4}ms{2}" -f $green, $result.Ms, $reset } else { "{0}✖ 응답 없음{1}" -f $red, $reset }
            [Console]::Write(("`r$esc[K {0}  {1}· {2}회 연속 · {3} 유지 · 확인 {4}회{5}" -f $head, $gray, $streak, (Format-PingDuration $held), $checks, $reset))

            if ($Count -gt 0 -and $checks -ge $Count) { break }
            Start-Sleep -Seconds $Interval
        }
    }
    finally {
        # Ctrl+C로 끊겨도 갱신 줄을 지우고 요약을 남긴다.
        [Console]::Write("`r$esc[K")

        if ($false -eq $state) { $downTotal += ((Get-Date) - $since).TotalSeconds }

        Write-Host ("[{0:HH:mm:ss}] 감시 종료  ·  총 {1}  ·  확인 {2}회  ·  상태 변경 {3}회  ·  응답 없음 합계 {4}" -f
            (Get-Date), (Format-PingDuration ((Get-Date) - $startedAt).TotalSeconds), $checks, $changes, (Format-PingDuration $downTotal)) -ForegroundColor Cyan

        [Console]::OutputEncoding = $prevEncoding
    }
}

function p {
    # alias-fn: 대상(기본 SVIP)의 ping 상태를 한 줄로 지켜본다. (= ping-watch, 상태가 바뀔 때만 기록)
    ping-watch @args
}

function Test-TcpPort {
    # fnc-ignore
    # TCP 포트 하나에 접속을 시도해 열림 / 닫힘(거부) / 무응답(타임아웃)을 구분한다. (pt/rb 전용 - 시험 때 이 함수만 바꿔 끼운다)
    param(
        [string]$Target,
        [int]$Port,
        [int]$TimeoutMs = 1000
    )

    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $client = [System.Net.Sockets.TcpClient]::new()

    try {
        # 동기 Connect는 타임아웃을 정할 수 없어 ConnectAsync + Wait로 기다린다.
        if (-not $client.ConnectAsync($Target, $Port).Wait($TimeoutMs)) {
            return @{ State = 'timeout'; Ms = $TimeoutMs }
        }

        return @{ State = 'open'; Ms = [int]$watch.ElapsedMilliseconds }
    }
    catch {
        # 접속 거부(RST)와 이름 조회 실패가 모두 여기로 온다. Wait는 실패한 작업의 예외를 다시 던진다.
        return @{ State = 'closed'; Ms = [int]$watch.ElapsedMilliseconds }
    }
    finally {
        $watch.Stop()
        $client.Dispose()
    }
}

function Invoke-SvSsh {
    # fnc-ignore
    # 선택된 $SV에 명령 한 줄을 보내고 출력과 종료 코드를 돌려준다. (rs/rb 공용 - 시험 때 이 함수만 바꿔 끼운다)
    # config의 Host * RemoteCommand와 충돌하지 않게 무효화하고, 한글이 깨지지 않게 실행 중에만 UTF-8로 받는다.
    param(
        [string]$Command,
        [int]$ConnectTimeout = 5,
        [switch]$IncludeError
    )

    $prevEncoding = [Console]::OutputEncoding

    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

        $sshArgs = @(
            '-o', 'BatchMode=yes',
            '-o', ("ConnectTimeout={0}" -f $ConnectTimeout),
            '-o', 'RemoteCommand=none',
            '-o', 'RequestTTY=no',
            '-p', $global:SVPORT,
            $global:SV,
            $Command
        )

        $lines = if ($IncludeError) { @(& ssh @sshArgs 2>&1) } else { @(& ssh @sshArgs 2>$null) }

        return @{ Lines = $lines; ExitCode = $LASTEXITCODE }
    }
    finally {
        [Console]::OutputEncoding = $prevEncoding
    }
}

function pt {
    # 대상의 TCP 포트가 열렸는지 확인한다. 열림/닫힘/무응답을 구분해 표로 보여준다. (대상 생략 시 $SVIP, 포트 생략 시 SVPORT+22/80/443)
    param(
        [Parameter(Position = 0)]
        [string]$Target,

        [Parameter(Position = 1)]
        [string]$Ports,

        [Alias('t')][int]$Timeout = 1000
    )

    # 'pt 8080'처럼 대상을 생략하고 포트만 준 경우를 알아본다 (숫자·쉼표·범위만 있으면 포트로 본다).
    if ($Target -and -not $Ports -and $Target -match '^[0-9]+(\s*[-,]\s*[0-9]+)*$') {
        $Ports = $Target
        $Target = ''
    }

    if ([string]::IsNullOrWhiteSpace($Target)) {
        if ([string]::IsNullOrWhiteSpace($global:SVIP)) {
            Write-Host "사용법: pt [대상(IP/호스트명)] [포트목록] [-t 타임아웃ms]   (대상을 생략하면 선택된 SVIP - 먼저 ss로 서버 선택)" -ForegroundColor Yellow
            Write-Host "  예: pt 8080   /   pt 10.0.0.5 22,80,443   /   pt myhost 8000-8010 -t 500" -ForegroundColor DarkCyan
            return
        }

        $Target = [string]$global:SVIP
    }

    # 포트를 생략하면 ssh 포트와 흔한 서비스 포트를 함께 본다 (ping은 되는데 서비스가 안 뜬 상황 구분용).
    if ([string]::IsNullOrWhiteSpace($Ports)) {
        $Ports = (@($global:SVPORT, 22, 80, 443) | Where-Object { $_ }) -join ','
    }

    $requested = [System.Collections.Generic.List[int]]::new()
    $seen = @{}

    foreach ($chunk in ($Ports -split ',')) {
        $text = $chunk.Trim()
        if (-not $text) { continue }

        $range = $text -split '-', 2
        $first = 0
        $last = 0

        if (-not [int]::TryParse($range[0].Trim(), [ref]$first) -or
            ($range.Count -eq 2 -and -not [int]::TryParse($range[1].Trim(), [ref]$last))) {
            Write-Error ("포트 형식을 알 수 없습니다: {0}" -f $text)
            return
        }

        if ($range.Count -eq 1) { $last = $first }

        if ($first -lt 1 -or $last -gt 65535 -or $last -lt $first) {
            Write-Error ("포트 범위가 올바르지 않습니다: {0} (1-65535)" -f $text)
            return
        }

        for ($port = $first; $port -le $last; $port++) {
            if ($seen.ContainsKey($port)) { continue }
            $seen[$port] = $true
            $requested.Add($port)
        }
    }

    if ($requested.Count -eq 0) {
        Write-Error "확인할 포트가 없습니다."
        return
    }

    # 포트 스캐너가 아니라 서비스 확인용이므로 한 번에 보는 개수를 제한한다 (기본 타임아웃에서 최악 64초).
    if ($requested.Count -gt 64) {
        Write-Error ("한 번에 확인할 수 있는 포트는 64개까지입니다. (요청 {0}개)" -f $requested.Count)
        return
    }

    # 이름을 못 찾은 경우를 '포트 닫힘'과 섞지 않도록 주소는 미리 한 번만 조회한다.
    $address = $null

    if (-not [System.Net.IPAddress]::TryParse($Target, [ref]$address)) {
        try {
            $address = @([System.Net.Dns]::GetHostAddresses($Target))[0]
        }
        catch {
            Write-Error ("주소를 찾지 못했습니다: {0}" -f $Target)
            return
        }
    }

    $ip = $address.IPAddressToString

    $shown = if ($global:SV -and $Target -eq [string]$global:SVIP) { "{0} ({1})" -f $global:SV, $ip }
        elseif ($Target -ne $ip) { "{0} ({1})" -f $Target, $ip }
        else { $ip }

    # 어느 대상인지가 한눈에 들어오도록 rl과 같은 굵은 코랄 머리글을 쓴다.
    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    Write-Host ("{0}port:$esc[0m {1}{2}$esc[0m  {0}(포트 {3}개 · 타임아웃 {4}ms)$esc[0m" -f $sub, $head, $shown, $requested.Count, $Timeout)

    $services = @{
        21 = 'ftp'; 22 = 'ssh'; 23 = 'telnet'; 25 = 'smtp'; 53 = 'dns'; 80 = 'http'
        111 = 'rpcbind'; 123 = 'ntp'; 139 = 'smb'; 389 = 'ldap'; 443 = 'https'; 445 = 'smb'
        514 = 'syslog'; 873 = 'rsync'; 1521 = 'oracle'; 2049 = 'nfs'; 3000 = 'http-alt'
        3306 = 'mysql'; 3389 = 'rdp'; 5432 = 'postgres'; 5900 = 'vnc'; 6379 = 'redis'
        8000 = 'http-alt'; 8080 = 'http-alt'; 8443 = 'https-alt'; 9000 = 'http-alt'
        9200 = 'elastic'; 27017 = 'mongo'
    }

    $openCount = 0

    foreach ($port in $requested) {
        $result = Test-TcpPort -Target $ip -Port $port -TimeoutMs $Timeout

        switch ($result.State) {
            'open' { $mark = '●'; $state = '열림  '; $color = 'Green'; $openCount++ }
            'closed' { $mark = '✖'; $state = '닫힘  '; $color = 'Red' }
            default { $mark = '○'; $state = '무응답'; $color = 'DarkYellow' }
        }

        $took = if ($result.State -eq 'timeout') { "{0}ms 초과" -f $Timeout } else { "{0}ms" -f $result.Ms }

        $note = if ($services.ContainsKey($port)) { $services[$port] } else { '' }

        if ("$port" -eq "$($global:SVPORT)" -and $Target -eq [string]$global:SVIP) {
            $note = if ($note) { "{0} · SVPORT" -f $note } else { 'SVPORT' }
        }

        Write-Host ("  {0,5}/tcp  " -f $port) -NoNewline
        Write-Host ("{0} {1}" -f $mark, $state) -NoNewline -ForegroundColor $color
        Write-Host ("  {0,-11}" -f $took) -NoNewline -ForegroundColor DarkGray
        Write-Host $note -ForegroundColor DarkCyan
    }

    Write-Host ("  {0}열림 {1}개 / 확인 {2}개$esc[0m" -f $sub, $openCount, $requested.Count)
}

function rb {
    # 선택된 SV가 재부팅으로 내려갔다 올라오는 과정을 한 줄에서 지켜본다. 재부팅 명령은 보내지 않는다.
    # (원격 셸에서 reboot을 친 뒤 빠져나와 실행한다. -c 복구되면 접속, -w 단계별 최대 대기(분), -i 확인 간격(초), 종료 Ctrl+C)
    param(
        [Alias('c')][switch]$Connect,
        [Alias('w')][double]$Wait = 10,
        [Alias('i')][int]$Interval = 2
    )

    if (-not (Test-ScpReady)) { return }

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"
    $green = "$esc[38;2;144;190;109m"
    $red = "$esc[38;2;255;39;64m"
    $gray = "$esc[38;2;141;153;174m"
    $reset = "$esc[0m"
    $target = [string]$global:SVIP

    Write-Host ("{0}reboot:$esc[0m {1}{2}$esc[0m  {0}({3}:{4} · {5})$esc[0m" -f $sub, $head, $global:SV, $target, $global:SVPORT, $global:SVID)
    Write-Host ("  {0}다운 확인 -> 응답 재개 -> ssh 포트 -> 로그인 순서로 기록합니다. (Ctrl+C 종료){1}" -f $sub, $reset)

    # 분 단위지만 0.5처럼 소수도 받는다 (짧게 확인하거나 시험할 때 쓴다).
    $limit = [TimeSpan]::FromMinutes([Math]::Max(0.01, $Wait))
    $startedAt = Get-Date
    $downAt = $null
    $upAt = $null
    $readyAt = $null

    # 이미 내려간 뒤에 실행했다면 다운 확인은 건너뛰고 복구만 기다린다.
    $first = Test-PingOnce -Target $target -TimeoutMs 1000

    if (-not $first.Ok) {
        $downAt = $startedAt
        Write-Host ("[{0:HH:mm:ss}] ✖ 이미 응답 없음 - 복구만 지켜봅니다." -f $startedAt) -ForegroundColor Red
    }

    # 갱신 줄은 [Console]::Write로 직접 쓰는데, 콘솔 기본 인코딩(CP949)에서는 ✖ 같은 문자가 ?로 깨진다.
    # 그래서 지켜보는 동안만 UTF-8로 바꿔 쓰고 끝나면 되돌린다. (ping-watch와 같은 방식)
    $prevEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

    try {
        # 1단계: 다운 확인 - 순간적인 유실과 구분하려고 연속 2회 무응답일 때 다운으로 본다.
        if (-not $downAt) {
            $missed = 0
            $phaseStart = Get-Date

            while ($true) {
                $result = Test-PingOnce -Target $target -TimeoutMs 1000
                $now = Get-Date

                if ($result.Ok) { $missed = 0 }
                else {
                    $missed++
                    if ($missed -ge 2) { $downAt = $now; break }
                }

                if (($now - $phaseStart) -gt $limit) { break }

                $line = if ($result.Ok) { "{0}● 응답 {1,4}ms{2}" -f $green, $result.Ms, $reset } else { "{0}✖ 무응답 {1}회{2}" -f $red, $missed, $reset }
                [Console]::Write(("`r$esc[K {0}  {1}· 다운 대기 · {2} 경과{3}" -f $line, $gray, (Format-PingDuration ($now - $phaseStart).TotalSeconds), $reset))
                Start-Sleep -Seconds $Interval
            }

            [Console]::Write("`r$esc[K")

            if (-not $downAt) {
                Write-Host ("[{0:HH:mm:ss}] 다운을 확인하지 못했습니다 ({1} 동안 계속 응답). 재부팅이 아직 시작되지 않았을 수 있습니다." -f (Get-Date), (Format-PingDuration $limit.TotalSeconds)) -ForegroundColor Yellow
                return
            }

            Write-Host ("[{0:HH:mm:ss}] ✖ 다운 확인  (감시 시작 후 {1})" -f $downAt, (Format-PingDuration ($downAt - $startedAt).TotalSeconds)) -ForegroundColor Red
        }

        # 2단계: 응답 재개 대기
        $phaseStart = Get-Date

        while ($true) {
            $result = Test-PingOnce -Target $target -TimeoutMs 1000
            $now = Get-Date

            if ($result.Ok) { $upAt = $now; break }
            if (($now - $phaseStart) -gt $limit) { break }

            [Console]::Write(("`r$esc[K {0}✖ 응답 없음{1}  {2}· 복구 대기 · {3} 경과{4}" -f $red, $reset, $gray, (Format-PingDuration ($now - $downAt).TotalSeconds), $reset))
            Start-Sleep -Seconds $Interval
        }

        [Console]::Write("`r$esc[K")

        if (-not $upAt) {
            Write-Host ("[{0:HH:mm:ss}] {1} 동안 응답이 돌아오지 않았습니다. p로 계속 지켜보세요." -f (Get-Date), (Format-PingDuration $limit.TotalSeconds)) -ForegroundColor Yellow
            return
        }

        Write-Host ("[{0:HH:mm:ss}] ● 응답 재개 {1}ms  (다운 {2} 지속)" -f $upAt, $result.Ms, (Format-PingDuration ($upAt - $downAt).TotalSeconds)) -ForegroundColor Green

        # 3단계: sshd 기동 - 포트가 열리고 실제로 로그인까지 되는지 확인한다.
        $phaseStart = Get-Date
        $portAt = $null

        while ($true) {
            $port = Test-TcpPort -Target $target -Port ([int]$global:SVPORT) -TimeoutMs 1000
            $now = Get-Date

            if ($port.State -eq 'open') { $portAt = $now; break }
            if (($now - $phaseStart) -gt $limit) { break }

            [Console]::Write(("`r$esc[K {0}○ {1} 포트 대기{2}  {3}· {4} 경과{5}" -f $gray, $global:SVPORT, $reset, $gray, (Format-PingDuration ($now - $upAt).TotalSeconds), $reset))
            Start-Sleep -Seconds $Interval
        }

        [Console]::Write("`r$esc[K")

        if (-not $portAt) {
            Write-Host ("[{0:HH:mm:ss}] ping은 되지만 {1} 포트가 열리지 않았습니다. pt로 확인해 보세요." -f (Get-Date), $global:SVPORT) -ForegroundColor Yellow
            return
        }

        Write-Host ("[{0:HH:mm:ss}] ● ssh {1} 포트 열림  (응답 재개 후 {2})" -f $portAt, $global:SVPORT, (Format-PingDuration ($portAt - $upAt).TotalSeconds)) -ForegroundColor Green

        # sshd가 막 떠서 잠깐 거절하는 경우가 있어 로그인은 몇 번 다시 시도한다.
        for ($try = 1; $try -le 3; $try++) {
            $login = Invoke-SvSsh -Command 'true'
            if ($login.ExitCode -eq 0) { $readyAt = Get-Date; break }
            Start-Sleep -Seconds $Interval
        }

        if ($readyAt) {
            Write-Host ("[{0:HH:mm:ss}] 복구 완료  ·  전체 {1}  ·  다운 {2}" -f $readyAt, (Format-PingDuration ($readyAt - $startedAt).TotalSeconds), (Format-PingDuration ($upAt - $downAt).TotalSeconds)) -ForegroundColor Cyan
        }
        else {
            Write-Host ("[{0:HH:mm:ss}] 포트는 열렸지만 ssh 로그인이 아직 되지 않습니다. 잠시 후 c로 접속해 보세요." -f (Get-Date)) -ForegroundColor Yellow
        }
    }
    finally {
        # Ctrl+C로 끊겨도 갱신 줄을 지우고 인코딩을 되돌린다.
        [Console]::Write("`r$esc[K")
        [Console]::OutputEncoding = $prevEncoding
    }

    if (-not $readyAt) { return }

    if ($Connect) { ssh-con }
    else { Write-Host ("  {0}c 로 접속 · rs 로 상태 확인{1}" -f $sub, $reset) }
}

function Clear-ChangedHostKey {
    # fnc-ignore
    # 서버의 호스트 키가 known_hosts 기록과 달라 접속이 막히는지 확인하고, 그럴 때만 해당 항목을 지운다.
    # (IP를 재사용한 다른 장비로 교체된 경우. 무조건 지우면 중간자 공격 경고 자체가 무의미해지므로
    #  실제 충돌이 확인될 때만 정리하고, 무엇을 지웠는지 화면에 남긴다.)
    # 반환값: 정리했으면 $true — 호출한 쪽이 새 키를 받아들이도록 옵션을 붙이는 데 쓴다.
    param(
        [Parameter(Mandatory = $true)]
        [string]$Destination,

        [string[]]$PortArgs = @()
    )

    $probe = & ssh @PortArgs -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes `
        -o RemoteCommand=none -o RequestTTY=no $Destination exit 2>&1
    $text = $probe | Out-String

    if ($text -notmatch 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed') {
        return $false
    }

    # known_hosts에는 별칭이 아니라 실제 접속 대상(HostName)이 기록되므로 그 이름으로 지운다.
    $target = $Destination -replace '^.*@', ''
    $resolved = & ssh -G @PortArgs $Destination 2>$null |
        Where-Object { $_ -match '^hostname\s+(.+)$' } |
        ForEach-Object { $matches[1] } |
        Select-Object -First 1
    if ($resolved) { $target = $resolved }

    Write-Host "서버의 호스트 키가 기존 known_hosts 기록과 다릅니다 (IP 재사용 등으로 장비가 바뀐 경우)." -ForegroundColor Yellow
    Write-Host ("기존 항목을 정리한 뒤 등록을 계속합니다: {0}" -f $target) -ForegroundColor Yellow

    # 지우기와 새 키 기록을 한 잠금 안에서 한다. 다른 창의 del-host가 파일을 다시 쓰는 도중에
    # 이 창의 ssh가 새 키를 덧붙이면 그 줄이 사라지므로, 새 키는 여기서 미리 기록해 둔다
    # (인증 전 단계에서 기록되므로 비밀번호가 없어도 된다 - 이후 ssh는 known_hosts를 쓰지 않는다).
    $lock = Enter-FileLock 'known_hosts'
    try {
        del-host $target
        & ssh @PortArgs -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o PasswordAuthentication=no -o ConnectTimeout=5 `
            -o RemoteCommand=none -o RequestTTY=no $Destination exit 2>$null | Out-Null
    }
    finally {
        Exit-FileLock $lock
    }

    return $true
}

function Show-AuthUsage {
    # fnc-ignore
    Write-Host "사용법: auth [계정@서버IP | ssh별칭] [포트]" -ForegroundColor Yellow
    Write-Host "  auth                    : ss로 선택한 서버(`$SV)에 등록 (포트는 선택 시 값 사용)" -ForegroundColor DarkCyan
    Write-Host "  auth user@10.0.0.5      : 기본 포트(22)로 등록" -ForegroundColor DarkCyan
    Write-Host "  auth user@10.0.0.5 2222 : 22가 아닌 포트는 두 번째 인자로 지정" -ForegroundColor DarkCyan
    Write-Host "  auth myhost             : ssh config 별칭 사용 (포트는 config의 Port 값 적용)" -ForegroundColor DarkCyan
    Write-Host "  auth myhost 2222        : 별칭을 쓰면서 포트만 따로 지정" -ForegroundColor DarkCyan
}

function auth
{
    # 서버에 SSH 공개키를 등록해 비밀번호 없이 접속하도록 설정한다.
    param(
        [Parameter(Position = 0)]
        [string]$Target,

        [Parameter(Position = 1)]
        [int]$Port = 0,

        [Alias('h')]
        [switch]$Help
    )

    # -h/-Help는 스위치로 바인딩되지만 --help, -?, /? 는 $Target에 문자열로 들어온다.
    # (지원하지 않는 옵션이 서버 이름으로 해석돼 엉뚱한 등록을 시도하는 것을 막는다.)
    if ($Help -or $Target -match '^(--?help|[-/]\?|/h)$') {
        Show-AuthUsage
        return
    }

    foreach ($cmd in 'ssh', 'ssh-keygen') {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
            Write-Error ("{0} 명령을 찾을 수 없습니다. OpenSSH 클라이언트 설치를 확인해 주세요." -f $cmd)
            return
        }
    }

    # 접속 대상: 인자가 있으면 인자(계정@서버IP)를, 없으면 sss로 선택한 $SV를 사용한다.
    $portArgs = @()
    if ($Target) {
        $dest = $Target
        if ($Port -gt 0) { $portArgs = @('-p', $Port) }
    }
    elseif (-not [string]::IsNullOrWhiteSpace([string]$global:SV)) {
        $dest = $global:SV
        if ($Port -gt 0) { $portArgs = @('-p', $Port) }
        elseif ($global:SVPORT) { $portArgs = @('-p', $global:SVPORT) }
    }
    else {
        Show-AuthUsage
        return
    }

    # 같은 IP를 쓰던 다른 장비로 바뀌었으면 옛 호스트 키 때문에 접속 자체가 막히므로 먼저 정리한다.
    # 정리한 경우에만 새 호스트 키를 자동으로 받아들인다(이미 사용자가 재등록을 의도한 상황).
    $hostKeyArgs = @()
    if (Clear-ChangedHostKey -Destination $dest -PortArgs $portArgs) {
        $hostKeyArgs = @('-o', 'StrictHostKeyChecking=accept-new')
    }

    $sshDir = Join-Path $HOME '.ssh'
    $pubKeys = @(Get-ChildItem -Path (Join-Path $sshDir '*.pub') -File -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath ($_.FullName -replace '\.pub$', '') })

    # 1) 로컬 키 중 하나라도 이미 등록되어 있으면 바로 종료
    foreach ($pub in $pubKeys) {
        $priv = $pub.FullName -replace '\.pub$', ''
        & ssh @portArgs @hostKeyArgs -i $priv -o IdentitiesOnly=yes -o BatchMode=yes -o PasswordAuthentication=no -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no $dest exit 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host ("이미 SSH 키가 등록되어 있습니다: {0} ({1})" -f $dest, $pub.Name) -ForegroundColor Green
            return
        }
    }

    # 2) 사용할 키 결정: 없으면 생성, 하나면 그대로, 여러 개면 사용자에게 선택받기
    if ($pubKeys.Count -eq 0) {
        $keyPath = Join-Path $sshDir 'id_ed25519'
        $pubKeyPath = "$keyPath.pub"

        # 여러 창에서 동시에 실행하면 서로 키를 덮어쓰거나 ssh-keygen이 덮어쓸지 묻는다.
        # 한 창씩 만들고, 기다리는 동안 다른 창이 만든 키가 있으면 그것을 쓴다.
        $keyLock = Enter-FileLock 'ssh-key'
        try {
            if (-not (Test-Path -LiteralPath $sshDir)) {
                New-Item -ItemType Directory -Path $sshDir | Out-Null
            }
            if ((Test-Path -LiteralPath $keyPath) -and (Test-Path -LiteralPath $pubKeyPath)) {
                Write-Host ("다른 창에서 만든 키를 사용합니다: {0}" -f $keyPath) -ForegroundColor DarkCyan
            }
            elseif (Test-Path -LiteralPath $keyPath) {
                # 개인키만 있고 .pub이 없는 경우: 개인키를 덮어쓰지 않고 공개키만 다시 뽑아낸다.
                Write-Host ("기존 개인키에서 공개키를 복원합니다: {0}" -f $keyPath) -ForegroundColor Yellow
                & ssh-keygen -y -f $keyPath | Set-Content -LiteralPath $pubKeyPath -Encoding ascii
                if ($LASTEXITCODE -ne 0) {
                    Remove-Item -LiteralPath $pubKeyPath -ErrorAction SilentlyContinue
                    Write-Error "공개키 복원에 실패했습니다."
                    return
                }
            }
            else {
                Write-Host ("SSH 키가 없어 새로 생성합니다: {0}" -f $keyPath) -ForegroundColor Yellow
                # PS 7.3 미만은 빈 문자열 인자가 네이티브 명령에 유실되므로 '""' 로 넘겨야 한다.
                $emptyPass = if ($PSVersionTable.PSVersion -ge [version]'7.3') { '' } else { '""' }
                & ssh-keygen -q -t ed25519 -f $keyPath -N $emptyPass
                if ($LASTEXITCODE -ne 0) {
                    Write-Error "SSH 키 생성에 실패했습니다."
                    return
                }
            }
        }
        finally {
            Exit-FileLock $keyLock
        }
    }
    elseif ($pubKeys.Count -eq 1) {
        $pubKeyPath = $pubKeys[0].FullName
    }
    else {
        Write-Host "등록할 SSH 키를 선택해 주세요:" -ForegroundColor Cyan
        for ($i = 0; $i -lt $pubKeys.Count; $i++) {
            Write-Host ("  [{0}] {1}" -f ($i + 1), $pubKeys[$i].Name)
        }
        $choice = Read-Host ("번호 입력 (1-{0})" -f $pubKeys.Count)
        $index = 0
        if (-not [int]::TryParse($choice, [ref]$index) -or $index -lt 1 -or $index -gt $pubKeys.Count) {
            Write-Host "잘못된 선택입니다. 취소합니다." -ForegroundColor Yellow
            return
        }
        $pubKeyPath = $pubKeys[$index - 1].FullName
    }

    # 3) 공개키를 원격 authorized_keys에 추가 (이미 같은 줄이 있으면 건너뜀)
    #    최초 접속이므로 여기서 서버 비밀번호를 물어본다.
    Write-Host ("공개키 등록: {0} -> {1}" -f (Split-Path $pubKeyPath -Leaf), $dest) -ForegroundColor Green
    Write-Host "서버 접속 비밀번호를 입력해 주세요." -ForegroundColor Yellow
    # 여러 창에서 같은 서버에 동시에 등록해도 같은 줄이 두 번 들어가지 않게 authorized_keys 자체에 flock을 건다(flock이 없는 서버는 잠금 없이 진행).
    $remoteCmd = 'umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; k=$(cat); { command -v flock >/dev/null 2>&1 && flock -w 30 9; grep -qxF "$k" ~/.ssh/authorized_keys || echo "$k" >> ~/.ssh/authorized_keys; } 9>>~/.ssh/authorized_keys'
    Get-Content -LiteralPath $pubKeyPath -TotalCount 1 | & ssh @portArgs @hostKeyArgs -o RemoteCommand=none -o RequestTTY=no $dest $remoteCmd
    if ($LASTEXITCODE -ne 0) {
        Write-Error ("공개키 등록에 실패했습니다 (exit code: {0})" -f $LASTEXITCODE)
        return
    }

    # 4) 등록한 키로 실제 접속되는지 확인
    $privKeyPath = $pubKeyPath -replace '\.pub$', ''
    & ssh @portArgs @hostKeyArgs -i $privKeyPath -o IdentitiesOnly=yes -o BatchMode=yes -o PasswordAuthentication=no -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no $dest exit 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host ("SSH 키 등록 완료 ({0})" -f $dest) -ForegroundColor Green
    }
    else {
        Write-Host "키는 등록했지만 키 인증 확인에 실패했습니다. 서버의 sshd 설정(PubkeyAuthentication)을 확인해 주세요." -ForegroundColor Yellow
    }
}

function rsa-pubkey # show ssh rsa-public key
{
    cat $env:HOMEPATH/.ssh/id_rsa.pub
}

function Get-KeepTitleSnippet {
    # fnc-ignore
    # 원격 ~/.bashrc 끝에 붙일 블록. (따옴표가 많아 작은따옴표 here-string으로 그대로 들고 있는다)
    $snippet = @'
# >>> pws keep-title >>>
# Windows Terminal 탭 이름이 원격 셸 프롬프트에 덮이지 않게 한다. (windows: keep-title)
# 끄려면 아래 PWS_KEEP_TITLE=1 줄을 주석 처리하고 다시 접속한다. (블록 제거: keep-title -r)
PWS_KEEP_TITLE=1
if [ -n "${PWS_KEEP_TITLE:-}" ] && [ -n "${PS1:-}" ]; then
    # 1) PS1에 박힌 제목 설정 제거: \[\e]0;...\] 또는 \[\033]0;...\]
    #    제목 문자열 안에 \u \h \w 같은 백슬래시가 들어가므로 닫는 ] 까지 통째로 지운다.
    _pws_ps1=$(printf '%s' "$PS1" | sed -e 's/\\\[\\e\]0;[^]]*\]//g' -e 's/\\\[\\033\]0;[^]]*\]//g')

    # 프롬프트가 통째로 비면 위험하므로 남은 내용이 있을 때만 바꾼다.
    if [ -n "$_pws_ps1" ]; then PS1=$_pws_ps1; fi
    unset _pws_ps1

    # 2) PROMPT_COMMAND가 제목을 쓰면 그 부분만 빼고 나머지 일은 남긴다.
    case "${PROMPT_COMMAND:-}" in
        *']0;'*)
            PROMPT_COMMAND=$(printf '%s' "$PROMPT_COMMAND" | sed -E 's/[^;]*\]0;[^;]*(;|$)//g')
            ;;
    esac
fi
# <<< pws keep-title <<<
'@

    $snippet -replace "`r`n", "`n"
}

function Invoke-RemoteBashScript {
    # fnc-ignore
    # 원격에서 bash 스크립트를 실행한다. (시험 때 이 함수만 바꿔 끼운다)
    # 스크립트는 base64로 실어 보낸다 - 따옴표·줄바꿈이 중간에 깨지지 않는다.
    param(
        [string]$Destination,
        [string[]]$PortArgs = @(),
        [string]$Script
    )

    $body = ($Script -replace "`r`n", "`n")
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($body))
    $remote = "echo {0} | base64 -d | bash -s" -f $encoded

    $prevEncoding = [Console]::OutputEncoding

    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $lines = @(& ssh -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no @PortArgs $Destination $remote 2>&1)
        return @{ Lines = @($lines | ForEach-Object { [string]$_ }); ExitCode = $LASTEXITCODE }
    }
    finally {
        [Console]::OutputEncoding = $prevEncoding
    }
}

function Get-KeepTitleResult {
    # fnc-ignore
    # 원격 스크립트가 남긴 'KEY=값' 줄에서 값을 꺼낸다.
    param([object]$Response, [string]$Key)

    foreach ($line in @($Response.Lines)) {
        if ($line -match ("^{0}=(.*)$" -f [regex]::Escape($Key))) { return $Matches[1].Trim() }
    }

    ''
}

function keep-title {
    # 원격 서버의 ~/.bashrc에 '탭 제목 덮어쓰기 방지' 블록을 넣는다. (bash 전용, 서버마다 한 번, -r 제거, -h 사용법)
    param(
        [Parameter(Position = 0)]
        [string]$Target,

        [Parameter(Position = 1)]
        [int]$Port = 0,

        [Alias('r')]
        [switch]$Remove,

        [Alias('h')]
        [switch]$Help
    )

    if ($Help -or $Target -match '^(--?help|[-/]\?|/h)$') {
        Write-Host "사용법: keep-title [대상] [포트]      원격 ~/.bashrc에 탭 제목 보호 블록을 넣는다" -ForegroundColor Yellow
        Write-Host "        keep-title -r [대상] [포트]   넣었던 블록을 제거한다" -ForegroundColor Yellow
        Write-Host "  대상을 생략하면 선택된 SV. 접속 계정의 bash 프롬프트가 탭 이름을 덮어쓰지 않게 한다." -ForegroundColor DarkCyan
        Write-Host "  bash 전용이며, 원격 ~/.bashrc는 고치기 전에 자동으로 백업한다." -ForegroundColor DarkCyan
        return
    }

    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Write-Error "ssh 명령을 찾지 못했습니다. OpenSSH Client가 설치되어 있어야 합니다."
        return
    }

    # 접속 대상: 인자가 있으면 인자를, 없으면 ss로 선택한 $SV를 쓴다. (auth와 같은 규칙)
    $portArgs = @()

    if ($Target) {
        $dest = $Target
        if ($Port -gt 0) { $portArgs = @('-p', $Port) }
    }
    elseif (-not [string]::IsNullOrWhiteSpace([string]$global:SV)) {
        $dest = [string]$global:SV
        if ($Port -gt 0) { $portArgs = @('-p', $Port) }
        elseif ($global:SVPORT) { $portArgs = @('-p', $global:SVPORT) }
    }
    else {
        Write-Host "사용법: keep-title [대상] [포트]   (대상을 생략하면 선택된 SV - 먼저 ss로 서버 선택)" -ForegroundColor Yellow
        return
    }

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    Write-Host ("{0}keep-title:$esc[0m {1}{2}$esc[0m  {0}({3})$esc[0m" -f
        $sub, $head, $dest, $(if ($Remove) { '블록 제거' } else { '블록 추가' }))

    if ($Remove) {
        $script = @'
file="$HOME/.bashrc"
if [ ! -f "$file" ]; then echo "RESULT=NOFILE"; exit 0; fi
# 여러 창에서 같은 서버에 동시에 실행해도 한 번에 하나씩 고치게 한다(flock이 없는 서버는 잠금 없이 진행).
exec 9>>"$file"
command -v flock >/dev/null 2>&1 && flock -w 30 9
if ! grep -q "pws keep-title" "$file"; then echo "RESULT=NOTFOUND"; exit 0; fi
backup="$file.bak-pws-$(date +%Y%m%d-%H%M%S)"
cp "$file" "$backup"
sed -i '/# >>> pws keep-title >>>/,/# <<< pws keep-title <<</d' "$file"
echo "RESULT=REMOVED"
echo "BACKUP=$backup"
'@
    }
    else {
        $script = @'
file="$HOME/.bashrc"
# 파일이 없으면 만들고(있으면 비우지 않는다), 여러 창에서 같은 서버에 동시에 실행해도
# 블록이 두 번 들어가지 않게 한 번에 하나씩 고친다(flock이 없는 서버는 잠금 없이 진행).
exec 9>>"$file"
command -v flock >/dev/null 2>&1 && flock -w 30 9
if grep -q "pws keep-title" "$file"; then echo "RESULT=ALREADY"; exit 0; fi
backup="$file.bak-pws-$(date +%Y%m%d-%H%M%S)"
cp "$file" "$backup"
cat >> "$file" <<'PWSKEEPTITLEEOF'
__SNIPPET__
PWSKEEPTITLEEOF
echo "RESULT=INSTALLED"
echo "BACKUP=$backup"
'@
        # -replace는 정규식 치환이라 스니펫 안의 ${...}를 그룹 참조로 해석한다. 문자 그대로 바꿔 넣는다.
        $script = $script.Replace('__SNIPPET__', (Get-KeepTitleSnippet).TrimEnd("`n"))
    }

    $response = Invoke-RemoteBashScript -Destination $dest -PortArgs $portArgs -Script $script

    if ($response.ExitCode -ne 0) {
        Write-Error ("원격 설정에 실패했습니다 (exit code: {0}) {1}" -f $response.ExitCode, (@($response.Lines) -join ' '))
        return
    }

    $result = Get-KeepTitleResult -Response $response -Key 'RESULT'
    $backup = Get-KeepTitleResult -Response $response -Key 'BACKUP'

    switch ($result) {
        'INSTALLED' { Write-Host ("  ~/.bashrc에 추가했습니다.  {0}(백업: {1})$esc[0m" -f $sub, $backup) -ForegroundColor Green }
        'ALREADY' { Write-Host "  이미 적용되어 있습니다." -ForegroundColor Green }
        'REMOVED' { Write-Host ("  블록을 제거했습니다.  {0}(백업: {1})$esc[0m" -f $sub, $backup) -ForegroundColor Green }
        'NOTFOUND' { Write-Host "  적용된 블록이 없습니다." -ForegroundColor Yellow }
        'NOFILE' { Write-Host "  원격에 ~/.bashrc가 없습니다." -ForegroundColor Yellow }
        default {
            Write-Error ("원격 응답을 알 수 없습니다: {0}" -f (@($response.Lines) -join ' '))
            return
        }
    }

    # 실제로 제목 설정이 사라졌는지 새 대화형 셸에서 확인한다.
    $verify = @'
out=$(bash -ic 'printf "%s|%s" "$PS1" "$PROMPT_COMMAND"' 2>/dev/null)
case "$out" in
    *']0;'*) echo "RESULT=TITLE_SET" ;;
    *) echo "RESULT=TITLE_CLEAN" ;;
esac
'@

    $checked = Invoke-RemoteBashScript -Destination $dest -PortArgs $portArgs -Script $verify
    $state = Get-KeepTitleResult -Response $checked -Key 'RESULT'

    if ($Remove) {
        if ($state -eq 'TITLE_SET') { Write-Host "  확인: 프롬프트가 다시 탭 이름을 바꿉니다 (원래 동작)." -ForegroundColor DarkCyan }
        return
    }

    if ($state -eq 'TITLE_CLEAN') {
        Write-Host "  확인: 새 셸에서 제목 설정이 사라졌습니다. 다음 접속부터 탭 이름이 유지됩니다." -ForegroundColor Green
    }
    elseif ($state -eq 'TITLE_SET') {
        Write-Host "  확인: 아직 제목을 설정합니다." -ForegroundColor Yellow
        Write-Host "  로그인 셸이 ~/.bashrc를 읽지 않거나(~/.bash_profile 확인), /etc 쪽 설정이 더 늦게 실행되는 경우입니다." -ForegroundColor DarkCyan
    }
    else {
        Write-Host "  확인 단계를 건너뛰었습니다 (원격에서 대화형 bash를 실행하지 못했습니다)." -ForegroundColor DarkCyan
    }
}

function init-sv {
    # alias-fn: 새 서버에 처음 붙일 때 필요한 설정을 한 번에 한다. (= auth 공개키 등록 + keep-title 탭 제목 보호)
    param(
        [Parameter(Position = 0)]
        [string]$Target,

        [Parameter(Position = 1)]
        [int]$Port = 0,

        [Alias('h')]
        [switch]$Help
    )

    if ($Help -or $Target -match '^(--?help|[-/]\?|/h)$') {
        Write-Host "사용법: init-sv [대상] [포트]   새 서버 초기 설정 (auth 등록 -> keep-title)" -ForegroundColor Yellow
        Write-Host "  대상·포트 규칙은 auth와 같다. 생략하면 선택된 SV를 쓴다." -ForegroundColor DarkCyan
        Write-Host "  공개키 등록이 확인된 뒤에만 keep-title로 넘어간다 (keep-title은 bash 전용)." -ForegroundColor DarkCyan
        return
    }

    # 두 단계가 같은 서버를 보도록 대상을 여기서 한 번만 정한다. (auth/keep-title과 같은 규칙)
    if ($Target) {
        $dest = $Target
        $usePort = $Port
    }
    elseif (-not [string]::IsNullOrWhiteSpace([string]$global:SV)) {
        $dest = [string]$global:SV
        $usePort = if ($Port -gt 0) { $Port } elseif ($global:SVPORT) { [int]$global:SVPORT } else { 0 }
    }
    else {
        Write-Host "사용법: init-sv [대상] [포트]   (대상을 생략하면 선택된 SV - 먼저 ss로 서버 선택)" -ForegroundColor Yellow
        return
    }

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    Write-Host ("{0}init-sv:$esc[0m {1}{2}$esc[0m  {0}(공개키 등록 + 탭 제목 보호)$esc[0m" -f $sub, $head, $dest)
    Write-Host ""
    Write-Host "[1/2] auth - 공개키 등록" -ForegroundColor Cyan

    if ($usePort -gt 0) { auth $dest $usePort } else { auth $dest }

    # auth는 성공 여부를 돌려주지 않으므로, 비밀번호 없이 실제로 붙는지 여기서 직접 확인한다.
    $portArgs = if ($usePort -gt 0) { @('-p', $usePort) } else { @() }
    & ssh @portArgs -o BatchMode=yes -o PasswordAuthentication=no -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no $dest exit 2>$null

    if ($LASTEXITCODE -ne 0) {
        Write-Host ""
        Write-Host "키 인증이 아직 되지 않아 여기서 멈춥니다. (keep-title 건너뜀)" -ForegroundColor Yellow
        Write-Host ("  {0}auth를 다시 실행하거나, 서버의 sshd 설정(PubkeyAuthentication)을 확인해 주세요.$esc[0m" -f $sub)
        return
    }

    Write-Host ""
    Write-Host "[2/2] keep-title - 탭 제목 보호" -ForegroundColor Cyan

    keep-title $dest $usePort
}

function del-host {
    # known_hosts에서 지정한 IP 항목을 삭제한다(지울 항목이 있을 때만 백업, 최근 5개 유지).
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Ip
    )

    $knownHosts = Join-Path $HOME ".ssh\known_hosts"

    if (-not (Test-Path -LiteralPath $knownHosts)) {
        Write-Error ("known_hosts 파일이 없습니다: {0}" -f $knownHosts)
        return
    }

    # 여러 창에서 동시에 실행하면 서로 읽은 내용으로 덮어써 앞 창의 삭제가 되살아나므로 한 창씩 처리한다.
    $lock = Enter-FileLock 'known_hosts'
    try {
        $lines = @(Get-Content -LiteralPath $knownHosts)
        $result = New-Object System.Collections.Generic.List[string]
        $removedTokenCount = 0
        $removedLineCount = 0

        foreach ($line in $lines) {
            if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) {
                $result.Add($line)
                continue
            }

            if ($line -notmatch '^\s*(\S+)(.*)$') {
                $result.Add($line)
                continue
            }

            $hostField = $matches[1]
            $rest = $matches[2]

            if ($hostField.StartsWith('|1|') -or $hostField.StartsWith('|2|')) {
                $result.Add($line)
                continue
            }

            $hostEntries = $hostField -split ','
            $keptHosts = New-Object System.Collections.Generic.List[string]

            foreach ($entry in $hostEntries) {
                $isMatch = $false

                if ($entry -eq $Ip) {
                    $isMatch = $true
                }
                elseif ($entry -match '^\[(.+)\]:(\d+)$' -and $matches[1] -eq $Ip) {
                    $isMatch = $true
                }

                if ($isMatch) {
                    $removedTokenCount++
                }
                else {
                    $keptHosts.Add($entry)
                }
            }

            if ($keptHosts.Count -eq 0) {
                if ($hostEntries.Count -gt 0) {
                    $removedLineCount++
                }
                continue
            }

            if ($keptHosts.Count -ne $hostEntries.Count) {
                $result.Add(($keptHosts -join ',') + $rest)
            }
            else {
                $result.Add($line)
            }
        }

        if ($removedTokenCount -eq 0) {
            Write-Host ("삭제할 IP를 찾지 못했습니다: {0}" -f $Ip) -ForegroundColor Yellow
            return
        }

        # 실제로 지울 때만 백업한다. 같은 초에 여러 창이 백업해도 겹치지 않게 밀리초와 PID까지 붙인다.
        $backup = "{0}.{1}-{2}.bak" -f $knownHosts, (Get-Date -Format "yyyyMMddHHmmssfff"), $PID
        Copy-Item -LiteralPath $knownHosts -Destination $backup -Force

        # 백업은 최근 5개만 남긴다(이름의 시각 = 시간 순서, 예전 초 단위 이름도 같은 순서로 정렬된다).
        # Copy-Item은 원본의 수정 시각을 그대로 옮기므로 시각이 아니라 이름으로 고른다.
        Get-ChildItem -LiteralPath (Split-Path -Parent $knownHosts) -Filter 'known_hosts.*.bak' -File |
            Where-Object { $_.Name -match '^known_hosts\.\d{14}(\d{3}-\d+)?\.bak$' } |
            Sort-Object Name -Descending | Select-Object -Skip 5 |
            Remove-Item -Force -ErrorAction SilentlyContinue

        # 임시 파일에 다 쓴 뒤 한 번에 바꿔 끼운다. 그대로 덮어쓰면 쓰는 도중에 다른 창의 ssh가
        # 반쯤 빈 파일을 읽어 '처음 보는 서버'로 판단할 수 있다.
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $tmp = "{0}.tmp-{1}" -f $knownHosts, $PID
        [System.IO.File]::WriteAllLines($tmp, $result, $utf8NoBom)

        $replaced = $false
        for ($try = 0; $try -lt 10 -and -not $replaced; $try++) {
            # 다른 프로그램(ssh)이 잠깐 열고 있으면 실패하므로 몇 번 다시 시도한다.
            try { [System.IO.File]::Replace($tmp, $knownHosts, $null); $replaced = $true }
            catch { Start-Sleep -Milliseconds 100 }
        }
        if (-not $replaced) {
            Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
            [System.IO.File]::WriteAllLines($knownHosts, $result, $utf8NoBom)
        }

        Write-Host ("삭제 완료: {0}" -f $Ip) -ForegroundColor Green
        Write-Host ("삭제된 항목 수: {0}" -f $removedTokenCount)
        Write-Host ("완전히 제거된 라인 수: {0}" -f $removedLineCount)
        Write-Host ("backup: {0}" -f $backup) -ForegroundColor DarkCyan
    }
    finally {
        Exit-FileLock $lock
    }
}

#########################################################
# SSH 서버 선택 / 접속 영역 End
#########################################################


#########################################################
# ssh config 편집 (ssh-config) 영역 Start
#########################################################
# ~/.ssh/config의 Host 블록을 터미널에서 목록·추가·수정·삭제한다. (편집기를 열지 않는다)
# 손대지 않는 줄(주석·빈 줄·들여쓰기·다른 블록)은 그대로 두고, 고치기 전에 백업(config.bak-<시각>, 최근 5개)을 남긴다.
# 파일은 지우고 새로 만들지 않고 내용만 덮어쓴다 - Windows OpenSSH가 확인하는 파일 권한(ACL)을 그대로 두기 위해서다.

function Read-SshConfigDoc {
    # fnc-ignore
    # config 파일을 줄 단위로 읽는다. 줄바꿈(CRLF/LF)·BOM·마지막 줄바꿈 여부를 기억해 두었다가 그대로 다시 쓴다.
    param([string]$Path)

    # 빈 배열은 if 식을 거치면 $null로 풀리므로 형을 고정해 둔다 (빈 파일·없는 파일).
    [byte[]]$bytes = @()
    if (Test-Path -LiteralPath $Path) { $bytes = [IO.File]::ReadAllBytes($Path) }
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $text = if ($hasBom) { [Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3) } else { [Text.Encoding]::UTF8.GetString($bytes) }

    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $trailing = $text.EndsWith("`n")
    if ($text.EndsWith("`r`n")) { $text = $text.Substring(0, $text.Length - 2) }
    elseif ($trailing) { $text = $text.Substring(0, $text.Length - 1) }

    $lines = [System.Collections.Generic.List[string]]::new()
    if ($bytes.Length -gt 0) { foreach ($line in ($text -split "\r?\n")) { $lines.Add($line) } }

    [pscustomobject]@{
        Path     = $Path
        Lines    = $lines
        Newline  = $newline
        HasBom   = $hasBom
        Trailing = ($trailing -or $bytes.Length -eq 0)
    }
}

function Get-SshConfigKeyLine {
    # fnc-ignore
    # 설정 줄을 들여쓰기 / 키 / 구분자 / 값으로 나눈다. 주석·빈 줄 등 설정 줄이 아니면 아무것도 돌려주지 않는다.
    param([string]$Line)

    if ($Line.TrimStart().StartsWith('#')) { return }

    if ($Line -match '^(?<indent>\s*)(?<key>[A-Za-z][A-Za-z0-9]*)(?<sep>\s*=\s*|\s+)(?<value>\S.*?)\s*$') {
        $value = $Matches.value
        if ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) { $value = $value.Substring(1, $value.Length - 2) }

        [pscustomobject]@{ Indent = $Matches.indent; Key = $Matches.key; Sep = $Matches.sep; Value = $value }
    }
}

function Get-SshConfigBlocks {
    # fnc-ignore
    # Host / Match 줄마다 블록 하나. BodyEnd는 마지막 설정 줄 다음 - 그 뒤의 빈 줄·주석은 다음 블록의 머리말로 보고 건드리지 않는다.
    param($Doc)

    $lines = $Doc.Lines
    $heads = @(for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*(?i:host|match)(\s*=\s*|\s+)\S') { $i } })

    for ($n = 0; $n -lt $heads.Count; $n++) {
        $start = $heads[$n]
        $end = if ($n + 1 -lt $heads.Count) { $heads[$n + 1] } else { $lines.Count }

        $bodyEnd = $start + 1
        for ($j = $end - 1; $j -gt $start; $j--) {
            $t = $lines[$j].Trim()
            if ($t -and -not $t.StartsWith('#')) { $bodyEnd = $j + 1; break }
        }

        $null = $lines[$start] -match '^(?<indent>\s*)(?<kw>\S+?)(?:\s*=\s*|\s+)(?<rest>.*?)\s*$'
        $kind = if ($Matches.kw -ieq 'host') { 'Host' } else { 'Match' }
        $patterns = if ($kind -eq 'Host') { @(Split-SshTokens $Matches.rest) } else { @() }

        [pscustomobject]@{
            Kind     = $kind
            Start    = $start
            End      = $end
            BodyEnd  = $bodyEnd
            Indent   = $Matches.indent
            Keyword  = $Matches.kw
            Patterns = $patterns
        }
    }
}

function Get-SshConfigBlockFor {
    # fnc-ignore
    # 문서 안에서 별칭이 들어 있는 Host 블록 (처음 것).
    param($Doc, [string]$Alias)

    Get-SshConfigBlocks -Doc $Doc | Where-Object { $_.Kind -eq 'Host' -and @($_.Patterns | Where-Object { $_ -ieq $Alias }).Count } | Select-Object -First 1
}

function Get-SshConfigBlockValue {
    # fnc-ignore
    # 블록 안에서 키의 값 (처음 것, 없으면 빈 문자열).
    param($Doc, $Block, [string]$Key)

    for ($i = $Block.Start + 1; $i -lt $Block.BodyEnd; $i++) {
        $kv = Get-SshConfigKeyLine $Doc.Lines[$i]
        if ($kv -and $kv.Key -ieq $Key) { return $kv.Value }
    }
    ''
}

function Get-SshConfigIndent {
    # fnc-ignore
    # 새 설정 줄의 들여쓰기. 그 블록에 설정 줄이 있으면 그 들여쓰기, 없으면 파일에서 처음 보이는 들여쓰기, 그것도 없으면 공백 4칸.
    param($Doc, $Block)

    $ranges = @()
    if ($Block) { $ranges += , @(($Block.Start + 1), $Block.BodyEnd) }
    $ranges += , @(0, $Doc.Lines.Count)

    foreach ($range in $ranges) {
        for ($i = $range[0]; $i -lt $range[1]; $i++) {
            $kv = Get-SshConfigKeyLine $Doc.Lines[$i]
            if ($kv -and $kv.Indent -and $kv.Key -notmatch '^(?i:host|match|include)$') { return $kv.Indent }
        }
    }
    '    '
}

function Format-SshConfigValue {
    # fnc-ignore
    # 공백이 들어간 값은 큰따옴표로 감싼다 (예: 공백 있는 키 파일 경로).
    param([string]$Value)

    if ($Value -match '\s' -and -not ($Value.StartsWith('"') -and $Value.EndsWith('"'))) { return '"' + $Value + '"' }
    $Value
}

function Set-SshConfigKey {
    # fnc-ignore
    # 블록에 키를 넣거나 바꾼다. 이미 있으면 첫 줄의 값만 바꾸고(들여쓰기·키 표기 유지) 같은 키의 나머지 줄은 지운다. 없으면 마지막 설정 줄 뒤에 넣는다.
    param($Doc, $Block, [string]$Key, [string]$Value)

    $hits = @(for ($i = $Block.Start + 1; $i -lt $Block.BodyEnd; $i++) {
            $kv = Get-SshConfigKeyLine $Doc.Lines[$i]
            if ($kv -and $kv.Key -ieq $Key) { $i }
        })

    $text = Format-SshConfigValue $Value

    if ($hits.Count -gt 0) {
        $kv = Get-SshConfigKeyLine $Doc.Lines[$hits[0]]
        $Doc.Lines[$hits[0]] = "{0}{1}{2}{3}" -f $kv.Indent, $kv.Key, $kv.Sep, $text
        for ($n = $hits.Count - 1; $n -ge 1; $n--) { $Doc.Lines.RemoveAt($hits[$n]) }
        return
    }

    $indent = Get-SshConfigIndent -Doc $Doc -Block $Block
    $Doc.Lines.Insert($Block.BodyEnd, ("{0}{1} {2}" -f $indent, $Key, $text))
}

function Remove-SshConfigKey {
    # fnc-ignore
    # 블록에서 키를 모두 지운다. 지운 줄 수를 돌려준다.
    param($Doc, $Block, [string]$Key)

    $hits = @(for ($i = $Block.Start + 1; $i -lt $Block.BodyEnd; $i++) {
            $kv = Get-SshConfigKeyLine $Doc.Lines[$i]
            if ($kv -and $kv.Key -ieq $Key) { $i }
        })

    for ($n = $hits.Count - 1; $n -ge 0; $n--) { $Doc.Lines.RemoveAt($hits[$n]) }
    $hits.Count
}

function Remove-SshConfigBlankRun {
    # fnc-ignore
    # 줄을 지운 자리에 빈 줄이 겹치면 하나로 줄이고, 파일 맨 앞·맨 끝의 빈 줄은 없앤다.
    param($Doc, [int]$At)

    $lines = $Doc.Lines
    while ($At -gt 0 -and $At -lt $lines.Count -and -not $lines[$At - 1].Trim() -and -not $lines[$At].Trim()) { $lines.RemoveAt($At) }
    while ($lines.Count -gt 0 -and -not $lines[0].Trim()) { $lines.RemoveAt(0) }
    while ($lines.Count -gt 0 -and -not $lines[$lines.Count - 1].Trim()) { $lines.RemoveAt($lines.Count - 1) }
}

function Save-SshConfigDoc {
    # fnc-ignore
    # 백업을 남긴 뒤 같은 파일에 내용만 덮어쓴다(파일을 새로 만들지 않아 권한이 그대로 남는다). 백업 경로를 돌려준다.
    param($Doc)

    $path = $Doc.Path
    $backup = ''

    if (Test-Path -LiteralPath $path) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backup = "$path.bak-$stamp"
        $n = 1
        while (Test-Path -LiteralPath $backup) { $n++; $backup = "$path.bak-$stamp-$n" }
        Copy-Item -LiteralPath $path -Destination $backup

        # 백업은 최근 5개만 남긴다 (이름에 시각이 들어 있어 이름 순서 = 시간 순서).
        Get-ChildItem -LiteralPath (Split-Path -Parent $path) -Filter ((Split-Path -Leaf $path) + '.bak-*') -File |
            Sort-Object Name -Descending | Select-Object -Skip 5 | Remove-Item -Force -ErrorAction SilentlyContinue
    }

    $text = $Doc.Lines -join $Doc.Newline
    if ($Doc.Trailing -and $Doc.Lines.Count -gt 0) { $text += $Doc.Newline }

    $encoding = [System.Text.UTF8Encoding]::new($Doc.HasBom)
    $bytes = [byte[]](@($encoding.GetPreamble()) + @($encoding.GetBytes($text)))

    if (Test-Path -LiteralPath $path) {
        $stream = [IO.File]::Open($path, [IO.FileMode]::Truncate, [IO.FileAccess]::Write)
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
    }
    else {
        [IO.File]::WriteAllBytes($path, $bytes)
    }

    $backup
}

function Get-SshConfigHosts {
    # fnc-ignore
    # config(Include 포함)의 별칭마다 정의된 파일·블록·주요 값을 모은다. 같은 별칭이 여러 번 있으면 ssh처럼 처음 것만.
    param([string]$ConfigPath)

    $docs = @{}
    $seen = @{}

    foreach ($entry in @(Get-SshAliasesFromConfigFile -Path $ConfigPath -Visited @{})) {
        $key = $entry.Alias.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true

        if (-not $docs.ContainsKey($entry.Source)) { $docs[$entry.Source] = Read-SshConfigDoc -Path $entry.Source }
        $doc = $docs[$entry.Source]
        $block = Get-SshConfigBlockFor -Doc $doc -Alias $entry.Alias
        if (-not $block) { continue }

        [pscustomobject]@{
            Alias        = $entry.Alias
            Source       = $entry.Source
            Line         = $block.Start + 1
            Shared       = ($block.Patterns.Count -gt 1)
            HostName     = Get-SshConfigBlockValue -Doc $doc -Block $block -Key 'HostName'
            User         = Get-SshConfigBlockValue -Doc $doc -Block $block -Key 'User'
            Port         = Get-SshConfigBlockValue -Doc $doc -Block $block -Key 'Port'
            IdentityFile = Get-SshConfigBlockValue -Doc $doc -Block $block -Key 'IdentityFile'
        }
    }
}

function Test-SshConfigIsDefault {
    # fnc-ignore
    # 기본 config(~/.ssh/config)인지. 아니면 ssh를 부를 때 -F로 그 파일을 알려줘야 한다.
    param([string]$ConfigPath)

    try {
        [IO.Path]::GetFullPath((Expand-UserPath $ConfigPath)) -ieq [IO.Path]::GetFullPath((Join-Path $HOME '.ssh\config'))
    }
    catch { $false }
}

function Show-SshConfigEffective {
    # fnc-ignore
    # ssh가 실제로 읽는 값(ssh -G)을 한 줄로 보여준다. config 문법이 깨졌으면 여기서 드러난다.
    param([string]$ConfigPath, [string]$Alias, [string]$Backup)

    $fileArgs = if (Test-SshConfigIsDefault $ConfigPath) { @() } else { @('-F', (Expand-UserPath $ConfigPath)) }
    $out = @(& ssh @fileArgs -G $Alias 2>&1 | ForEach-Object { [string]$_ })

    if ($LASTEXITCODE -ne 0) {
        Write-Warning ("ssh가 config를 읽지 못했습니다: {0}" -f ($out -join ' '))
        if ($Backup) { Write-Host ("  되돌리려면: Copy-Item -LiteralPath '{0}' -Destination '{1}' -Force" -f $Backup, $ConfigPath) -ForegroundColor DarkCyan }
        return
    }

    $map = @{}
    foreach ($line in $out) {
        if ($line -match '^(\S+)\s+(.*)$' -and -not $map.ContainsKey($Matches[1])) { $map[$Matches[1]] = $Matches[2] }
    }

    Write-Host ("  확인(ssh -G): 주소 {0} · 사용자 {1} · 포트 {2}" -f $map['hostname'], $map['user'], $map['port']) -ForegroundColor DarkCyan
}

function Clear-SshConfigCache {
    # fnc-ignore
    # ss 선택기가 기억해 둔 조회 결과를 지워 바뀐 값이 바로 보이게 한다. 선택 중인 SV/DST면 다시 고르라고 알린다.
    param([string[]]$Alias)

    foreach ($name in @($Alias | Where-Object { $_ })) {
        if ($script:SshPickerDetailCache) { $script:SshPickerDetailCache.Remove($name.ToLowerInvariant()) }

        if ([string]$global:SV -ieq $name) { Write-Host ("  지금 선택된 SV입니다 - ss {0} 로 다시 고르면 바뀐 값이 반영됩니다." -f $name) -ForegroundColor Yellow }
        if ([string]$global:DST -ieq $name) { Write-Host ("  지금 선택된 DST입니다 - sd {0} 로 다시 고르면 바뀐 값이 반영됩니다." -f $name) -ForegroundColor Yellow }
    }
}

function Test-SshConfigAliasName {
    # fnc-ignore
    # 별칭으로 쓸 수 있는 이름인지 (공백·와일드카드·따옴표·# 불가).
    param([string]$Alias)

    -not [string]::IsNullOrWhiteSpace($Alias) -and $Alias -notmatch '[\s*?!#"'']'
}

function ConvertFrom-SshConfigOption {
    # fnc-ignore
    # -o 키=값 을 나눈다. 형식이 틀리면 $null.
    param([string]$Text)

    if ($Text -match '^\s*(?<key>[A-Za-z][A-Za-z0-9]*)\s*=\s*(?<value>.*?)\s*$' -and $Matches.value) {
        return [pscustomobject]@{ Key = $Matches.key; Value = $Matches.value }
    }
    $null
}

function Get-SshConfigBanner {
    # fnc-ignore
    # i번째 줄에서 그룹 머리(배너)를 찾는다. 3줄(#### / # 이름 / ####)과 1줄(#### 이름 ####)을 모두 받는다. 아니면 $null.
    param($Lines, [int]$At)

    $rule = '^\s*#{5,}\s*$'

    if ($At + 2 -lt $Lines.Count -and $Lines[$At] -match $rule -and $Lines[$At + 2] -match $rule -and
        $Lines[$At + 1] -match '^\s*#+\s*(?<name>[^#\s].*?)\s*#*\s*$') {
        return [pscustomobject]@{ Start = $At; End = $At + 3; Name = $Matches.name; Style = '3'; Width = $Lines[$At].Trim().Length }
    }

    if ($Lines[$At] -match '^\s*#{3,}\s+(?<name>[^#\s].*?)\s+#{3,}\s*$') {
        return [pscustomobject]@{ Start = $At; End = $At + 1; Name = $Matches.name; Style = '1'; Width = 0 }
    }

    $null
}

function New-SshConfigBannerLines {
    # fnc-ignore
    # 새 그룹 머리 줄. 파일에서 쓰던 모양(3줄이면 같은 폭)을 따른다.
    param([string]$Name, [string]$Style = '3', [int]$Width = 53)

    if ($Style -eq '1') { return , @("######### $Name #########") }
    $rule = '#' * [Math]::Max(10, $Width)
    , @($rule, "# $Name", $rule)
}

function Get-SshConfigLayout {
    # fnc-ignore
    # 순서를 바꿀 수 있는 부분을 '단위'(그룹 머리 또는 Host 블록)로 나눈다.
    #   Preamble: 첫 단위 앞(전역 설정·Include 등)  /  Units: 그룹 머리와 Host 블록(바로 위 주석 포함)  /  Tail: 첫 'Host *'·Match부터 끝(고정)
    # 단위 사이의 주석은 다음 단위에 붙여 함께 옮긴다 - 옮겨도 줄이 사라지지 않게.
    param($Doc)

    $lines = $Doc.Lines
    $blocks = @(Get-SshConfigBlocks -Doc $Doc)
    $fixed = $blocks | Where-Object { $_.Kind -eq 'Match' -or $_.Patterns -contains '*' } | Select-Object -First 1
    $limit = if ($fixed) { $fixed.Start } else { $lines.Count }

    $movable = @($blocks | Where-Object { $_.Start -lt $limit -and $_.Kind -eq 'Host' -and -not ($_.Patterns -contains '*') })
    $inBody = @{}
    foreach ($b in $movable) { for ($i = $b.Start + 1; $i -lt $b.BodyEnd; $i++) { $inBody[$i] = $true } }

    # 그룹 머리와 Host 블록을 파일 순서대로 늘어놓는다.
    $anchors = [System.Collections.Generic.List[object]]::new()
    $i = 0
    while ($i -lt $limit) {
        # $host는 PowerShell 예약 변수라 다른 이름을 쓴다.
        $hostBlock = $movable | Where-Object { $_.Start -eq $i } | Select-Object -First 1
        if ($hostBlock) {
            $anchors.Add([pscustomobject]@{ Type = 'Host'; Start = $i; End = $hostBlock.BodyEnd; Block = $hostBlock; Banner = $null })
            $i = $hostBlock.BodyEnd
            continue
        }

        if (-not $inBody.ContainsKey($i)) {
            $banner = Get-SshConfigBanner $lines $i
            if ($banner -and $banner.End -le $limit) {
                $anchors.Add([pscustomobject]@{ Type = 'Banner'; Start = $i; End = $banner.End; Block = $null; Banner = $banner })
                $i = $banner.End
                continue
            }
        }
        $i++
    }

    # 고정 부분은 'Host *' 바로 위에 붙은 설명 주석부터 (마지막 단위보다 앞으로는 안 간다).
    $regionEnd = $limit
    $floor = if ($anchors.Count) { $anchors[$anchors.Count - 1].End } else { 0 }
    if ($fixed) {
        while ($regionEnd -gt $floor -and $lines[$regionEnd - 1].TrimStart().StartsWith('#')) { $regionEnd-- }
    }

    $units = [System.Collections.Generic.List[object]]::new()
    $firstStart = $regionEnd
    $prevEnd = -1
    $id = 0

    foreach ($a in $anchors) {
        if ($prevEnd -lt 0) {
            # 첫 단위: 바로 위에 붙은 주석만 단위에 넣는다 (빈 줄 너머는 파일 머리말로 둔다).
            $start = $a.Start
            if ($a.Type -eq 'Host') { while ($start -gt 0 -and $lines[$start - 1].TrimStart().StartsWith('#')) { $start-- } }
            $firstStart = $start
        }
        else {
            $start = $prevEnd
            while ($start -lt $a.Start -and -not $lines[$start].Trim()) { $start++ }
        }

        $chunk = @(for ($j = $start; $j -lt $a.End; $j++) { $lines[$j] })
        $id++

        if ($a.Type -eq 'Banner') {
            $units.Add([pscustomobject]@{
                    Id = $id; Type = 'Banner'; Name = $a.Banner.Name; Lines = $chunk; StartLine = $start; EndLine = $a.End
                    BannerAt = ($a.Start - $start); Style = $a.Banner.Style; Width = $a.Banner.Width
                    Patterns = @(); HostName = ''
                })
        }
        else {
            $units.Add([pscustomobject]@{
                    Id = $id; Type = 'Host'; Name = ($a.Block.Patterns -join ' '); Lines = $chunk; StartLine = $start; EndLine = $a.End
                    BannerAt = -1; Style = ''; Width = 0
                    Patterns = @($a.Block.Patterns); HostName = (Get-SshConfigBlockValue -Doc $Doc -Block $a.Block -Key 'HostName')
                })
        }
        $prevEnd = $a.End
    }

    $lastEnd = if ($prevEnd -ge 0) { $prevEnd } else { $firstStart }
    $preamble = @(for ($j = 0; $j -lt $firstStart; $j++) { $lines[$j] })
    $tail = @(for ($j = $lastEnd; $j -lt $lines.Count; $j++) { $lines[$j] })

    # 새 그룹 머리를 만들 때 따를 모양: 파일의 첫 그룹 머리 (없으면 3줄, 폭 53, 머리 아래 빈 줄 없음).
    $firstBanner = $anchors | Where-Object { $_.Type -eq 'Banner' } | Select-Object -First 1
    $style = '3'; $width = 53; $gap = 0
    if ($firstBanner) {
        $style = $firstBanner.Banner.Style
        if ($firstBanner.Banner.Width) { $width = $firstBanner.Banner.Width }
        if ($firstBanner.End -lt $lines.Count -and -not $lines[$firstBanner.End].Trim()) { $gap = 1 }
    }

    [pscustomobject]@{
        Preamble   = $preamble
        Units      = $units
        Tail       = $tail
        RegionEnd  = $regionEnd
        Style      = $style
        Width      = $width
        BannerGap  = $gap
        HasBanners = [bool]$firstBanner
    }
}

function Get-SshConfigGroupOf {
    # fnc-ignore
    # 단위 목록에서 별칭마다 속한 그룹 이름 (그룹 머리 앞이면 빈 문자열).
    param($Units)

    $map = @{}
    $group = ''
    foreach ($u in $Units) {
        if ($u.Type -eq 'Banner') { $group = $u.Name; continue }
        foreach ($p in $u.Patterns) { $map[$p.ToLowerInvariant()] = $group }
    }
    $map
}

function ConvertTo-SshConfigLines {
    # fnc-ignore
    # 단위 순서대로 줄을 다시 짠다. 단위 사이는 빈 줄 하나, 그룹 머리 바로 아래는 파일에서 쓰던 간격.
    param($Layout)

    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $Layout.Preamble) { $out.Add($line) }
    while ($out.Count -gt 0 -and -not $out[$out.Count - 1].Trim()) { $out.RemoveAt($out.Count - 1) }

    $prev = $null
    foreach ($u in $Layout.Units) {
        if ($out.Count -gt 0) {
            $blank = if ($u.Type -eq 'Host' -and $prev -eq 'Banner') { $Layout.BannerGap } else { 1 }
            for ($k = 0; $k -lt $blank; $k++) { $out.Add('') }
        }
        foreach ($line in $u.Lines) { $out.Add($line) }
        $prev = $u.Type
    }

    $tail = @($Layout.Tail)
    $skip = 0
    while ($skip -lt $tail.Count -and -not $tail[$skip].Trim()) { $skip++ }
    if ($skip -lt $tail.Count) {
        if ($out.Count -gt 0) { $out.Add('') }
        for ($k = $skip; $k -lt $tail.Count; $k++) { $out.Add($tail[$k]) }
    }

    while ($out.Count -gt 0 -and -not $out[$out.Count - 1].Trim()) { $out.RemoveAt($out.Count - 1) }
    , $out
}

function Add-SshConfigLinesAt {
    # fnc-ignore
    # 줄 묶음을 끼워 넣는다. 앞 줄이 비어 있지 않으면 빈 줄 Gap개, 뒤 줄이 비어 있지 않으면 빈 줄 하나를 둔다.
    param($Doc, [int]$At, [string[]]$Lines, [int]$Gap = 1)

    $insert = [System.Collections.Generic.List[string]]::new()
    if ($At -gt 0 -and $Doc.Lines[$At - 1].Trim()) { for ($k = 0; $k -lt $Gap; $k++) { $insert.Add('') } }
    foreach ($line in $Lines) { $insert.Add($line) }
    if ($At -lt $Doc.Lines.Count -and $Doc.Lines[$At].Trim()) { $insert.Add('') }

    $Doc.Lines.InsertRange($At, $insert)
}

function Get-SshConfigUnitRange {
    # fnc-ignore
    # 단위 목록에서 i번째 그룹 머리가 거느린 범위 [i, 다음 그룹 머리) 의 끝.
    param($Units, [int]$Index)

    $end = $Index + 1
    while ($end -lt $Units.Count -and $Units[$end].Type -ne 'Banner') { $end++ }
    $end
}

function Get-SshConfigEmptyBanners {
    # fnc-ignore
    # Host가 하나도 없는 그룹 머리 단위들 (바로 다음 단위가 그룹 머리이거나 끝).
    param($Units)

    for ($i = 0; $i -lt $Units.Count; $i++) {
        if ($Units[$i].Type -eq 'Banner' -and (Get-SshConfigUnitRange $Units $i) -eq $i + 1) { $Units[$i] }
    }
}

function Remove-SshConfigLineRanges {
    # fnc-ignore
    # 줄 범위들([Start, End))을 뒤에서부터 지우고, 지운 자리마다 겹친 빈 줄을 하나로 줄인다.
    param($Doc, $Ranges)

    foreach ($r in @($Ranges | Sort-Object Start -Descending)) {
        $Doc.Lines.RemoveRange($r.Start, $r.End - $r.Start)
        Remove-SshConfigBlankRun -Doc $Doc -At $r.Start
    }
}

function Read-SshConfigArrangeKey {
    # fnc-ignore
    # 정리 화면의 키 입력 (시험 때 이 함수만 바꿔 끼운다).
    Read-SshPickerKey
}

function Show-SshConfigArrange {
    # fnc-ignore
    # 정리 화면을 그린다. 화면보다 길면 커서가 보이도록 위아래로 넘긴다.
    param($Units, [int]$Cursor, [int]$Held, [string]$Path, [bool]$HasTail, [string]$Message)

    $esc = [char]27
    # 보조 글자는 밝은 회색(250). 팔레트의 어두운 회색(90)은 배경 그림·반투명 배경 위에서 거의 안 보인다.
    $dim = "$esc[38;5;250m"
    $height = 30
    try { $height = [Console]::WindowHeight } catch { }
    $visible = [Math]::Max(5, $height - 6)

    $top = [Math]::Max(0, [Math]::Min($Cursor - [int]($visible / 2), $Units.Count - $visible))
    $nameWidth = [Math]::Min(40, (@($Units | Where-Object { $_.Type -eq 'Host' } | ForEach-Object { Get-TextDisplayWidth $_.Name }) + @(0) | Measure-Object -Maximum).Maximum)
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("$esc[H$esc[2J")
    [void]$sb.Append(("$esc[93mssh config 순서·그룹 정리$esc[0m  $dim{0}$esc[0m`n" -f $Path))
    [void]$sb.Append("$dim  ↑↓ 이동 | Space 잡기/놓기 (그룹 머리를 잡으면 그룹째) | n 새 그룹 | r 그룹 이름 | x 그룹 머리 지우기 | Enter 저장 | Esc 취소$esc[0m`n")
    [void]$sb.Append(("{0}`n" -f $(if ($Message) { "  $esc[33m$Message$esc[0m" } else { '' })))

    if ($Units.Count -gt 0 -and $Units[0].Type -eq 'Host' -and $top -eq 0) { [void]$sb.Append("  $dim(그룹 없음)$esc[0m`n") }

    $last = [Math]::Min($Units.Count, $top + $visible)
    for ($i = $top; $i -lt $last; $i++) {
        $u = $Units[$i]
        $mark = if ($i -eq $Cursor) { "$esc[92m>$esc[0m" } else { ' ' }
        $hold = if ($Held -ge 0 -and (($Units[$Held].Type -eq 'Host' -and $i -eq $Held) -or ($Units[$Held].Type -eq 'Banner' -and $i -ge $Held -and $i -lt (Get-SshConfigUnitRange $Units $Held)))) { "$esc[7m" } else { '' }

        if ($u.Type -eq 'Banner') {
            $count = (Get-SshConfigUnitRange $Units $i) - $i - 1
            [void]$sb.Append((" {0} {1}$esc[1;33m[{2}]$esc[0m  $dim{3}개$esc[0m`n" -f $mark, $hold, $u.Name, $count))
        }
        else {
            $pad = ' ' * [Math]::Max(0, $nameWidth - (Get-TextDisplayWidth $u.Name))
            [void]$sb.Append((" {0}   {1}{2}$esc[0m{3}  $dim{4}$esc[0m`n" -f $mark, $hold, $u.Name, $pad, $u.HostName))
        }
    }

    if ($last -lt $Units.Count) { [void]$sb.Append(("  $dim... 아래 {0}개 더$esc[0m`n" -f ($Units.Count - $last))) }
    if ($HasTail) { [void]$sb.Append("  $dim── Host * / Match 등 공통 블록 (자리 고정) ──$esc[0m`n") }

    [Console]::Write($sb.ToString())
}

function Invoke-SshConfigArrange {
    # fnc-ignore
    # 커서로 Host·그룹의 순서를 바꾸는 화면 (ssh-config -m). 저장하면 $true.
    param($Doc)

    $layout = Get-SshConfigLayout -Doc $Doc
    $units = [System.Collections.Generic.List[object]]::new()
    foreach ($u in $layout.Units) { $units.Add($u) }

    if ($units.Count -eq 0) {
        Write-Host '정리할 Host가 없습니다.' -ForegroundColor Yellow
        return $false
    }

    $original = (@($units | ForEach-Object { "{0}:{1}" -f $_.Id, $_.Name }) -join '|')
    $cursor = 0
    $held = -1
    $message = ''
    $nextId = 100000
    $saved = $false
    $esc = [char]27
    $hasTail = @($layout.Tail | Where-Object { $_.Trim() }).Count -gt 0

    # 그룹 머리 줄의 이름을 바꾼 새 단위 (머리 위에 붙어 있던 주석은 그대로 둔다).
    $renameBanner = {
        param($u, [string]$name)
        $lines = @($u.Lines)
        if ($u.Style -eq '1') { $lines[$u.BannerAt] = "######### $name #########" } else { $lines[$u.BannerAt + 1] = "# $name" }
        [pscustomobject]@{ Id = $u.Id; Type = 'Banner'; Name = $name; Lines = $lines; BannerAt = $u.BannerAt; Style = $u.Style; Width = $u.Width; Patterns = @(); HostName = '' }
    }

    $askName = {
        param([string]$Prompt)
        [Console]::Write("$esc[?25h")
        $answer = ([string](Read-Host $Prompt)).Trim()
        [Console]::Write("$esc[?25l")
        $answer
    }

    [Console]::Write("$esc[?1049h$esc[?25l")

    try {
        # switch 안의 break는 switch만 빠져나오므로 루프에 이름을 붙여 Enter/Esc에서 빠져나온다.
        :arrange while ($true) {
            Show-SshConfigArrange -Units $units -Cursor $cursor -Held $held -Path $Doc.Path -HasTail $hasTail -Message $message
            $message = ''
            $key = Read-SshConfigArrangeKey

            switch ($key) {
                'UpArrow' {
                    if ($held -lt 0) { $cursor = [Math]::Max(0, $cursor - 1); break }

                    if ($units[$held].Type -eq 'Host') {
                        if ($held -gt 0) { $tmp = $units[$held - 1]; $units[$held - 1] = $units[$held]; $units[$held] = $tmp; $held--; $cursor = $held }
                        break
                    }

                    # 그룹째 옮기기: 앞 그룹 머리를 찾아 그 앞으로. 그룹 없는 Host들 위로는 못 간다(그들이 이 그룹에 들어가 버린다).
                    $prev = $held - 1
                    while ($prev -ge 0 -and $units[$prev].Type -ne 'Banner') { $prev-- }
                    if ($prev -lt 0) { $message = '그룹 없는 Host들보다 위로는 옮길 수 없습니다.'; break }

                    $end = Get-SshConfigUnitRange $units $held
                    $span = $units.GetRange($held, $end - $held)
                    $units.RemoveRange($held, $end - $held)
                    $units.InsertRange($prev, $span)
                    $held = $prev; $cursor = $prev
                }
                'DownArrow' {
                    if ($held -lt 0) { $cursor = [Math]::Min($units.Count - 1, $cursor + 1); break }

                    if ($units[$held].Type -eq 'Host') {
                        if ($held -lt $units.Count - 1) { $tmp = $units[$held + 1]; $units[$held + 1] = $units[$held]; $units[$held] = $tmp; $held++; $cursor = $held }
                        break
                    }

                    $end = Get-SshConfigUnitRange $units $held
                    if ($end -ge $units.Count) { $message = '마지막 그룹입니다.'; break }
                    $nextEnd = Get-SshConfigUnitRange $units $end
                    $span = $units.GetRange($end, $nextEnd - $end)
                    $units.RemoveRange($end, $nextEnd - $end)
                    $units.InsertRange($held, $span)
                    $held += $span.Count; $cursor = $held
                }
                'PageUp' { if ($held -lt 0) { $cursor = [Math]::Max(0, $cursor - 10) } }
                'PageDown' { if ($held -lt 0) { $cursor = [Math]::Min($units.Count - 1, $cursor + 10) } }
                'Home' { if ($held -lt 0) { $cursor = 0 } }
                'End' { if ($held -lt 0) { $cursor = $units.Count - 1 } }
                'Spacebar' { $held = if ($held -ge 0) { -1 } else { $cursor } }
                'N' {
                    $held = -1
                    $name = & $askName '새 그룹 이름 (지금 줄 위에 만든다, 빈 값이면 취소)'
                    if (-not $name) { break }
                    if (@($units | Where-Object { $_.Type -eq 'Banner' -and $_.Name -ieq $name }).Count) { $message = "이미 있는 그룹입니다: $name"; break }
                    $nextId++
                    $lines = New-SshConfigBannerLines -Name $name -Style $layout.Style -Width $layout.Width
                    $units.Insert($cursor, [pscustomobject]@{ Id = $nextId; Type = 'Banner'; Name = $name; Lines = $lines; BannerAt = 0; Style = $layout.Style; Width = $layout.Width; Patterns = @(); HostName = '' })
                }
                'R' {
                    if ($units[$cursor].Type -ne 'Banner') { $message = '그룹 머리 줄에서 r 을 누르세요.'; break }
                    $held = -1
                    $name = & $askName ("그룹 이름 [{0}] (빈 값이면 그대로)" -f $units[$cursor].Name)
                    if (-not $name -or $name -ceq $units[$cursor].Name) { break }
                    if (@($units | Where-Object { $_.Type -eq 'Banner' -and $_.Name -ieq $name -and $_.Id -ne $units[$cursor].Id }).Count) { $message = "이미 있는 그룹입니다: $name"; break }
                    $units[$cursor] = & $renameBanner $units[$cursor] $name
                }
                'X' {
                    if ($units[$cursor].Type -ne 'Banner') { $message = '그룹 머리 줄에서 x 를 누르세요.'; break }
                    $held = -1
                    $message = "그룹 머리를 지웠습니다: $($units[$cursor].Name) (Host들은 위 그룹으로 들어갑니다)"
                    $units.RemoveAt($cursor)
                    $cursor = [Math]::Min($cursor, $units.Count - 1)
                }
                'Enter' { $saved = $true; break arrange }
                'Escape' { break arrange }
                'Q' { break arrange }
            }
        }
    }
    finally {
        # Ctrl+C로 끝나도 화면은 원래대로 돌린다 (파일은 저장하지 않는다).
        [Console]::Write("$esc[?1049l$esc[?25h")
    }

    if (-not $saved) {
        Write-Host '취소했습니다. (파일은 그대로)' -ForegroundColor DarkCyan
        return $false
    }

    $now = (@($units | ForEach-Object { "{0}:{1}" -f $_.Id, $_.Name }) -join '|')
    if ($now -eq $original) {
        Write-Host '바뀐 것이 없습니다.' -ForegroundColor DarkCyan
        return $false
    }

    $layout.Units = $units
    $newLines = ConvertTo-SshConfigLines -Layout $layout
    $Doc.Lines.Clear()
    $Doc.Lines.AddRange($newLines)
    $true
}

function Read-SshConfigAddAnswers {
    # fnc-ignore
    # ssh-config -a 를 인자 없이 썼을 때 항목마다 묻는다. 한 줄 입력과 같은 값(Names·IdentityFile·Group)을 돌려주고, 취소면 $null.
    # 주소에 사용자@·:포트를 적으면 그 칸은 묻지 않는다. 키 파일·그룹은 목록에서 고른다(Select-TabPickerItem).
    param([string]$ConfigPath)

    $esc = [char]27
    $sub = "$esc[38;5;245m"
    $mainPath = [IO.Path]::GetFullPath((Expand-UserPath $ConfigPath))
    $hosts = @(Get-SshConfigHosts -ConfigPath $ConfigPath)
    $ask = { param([string]$Label) ([string](Read-Host ("  {0}" -f $Label))).Trim() }
    $warn = { param([string]$Text) Write-Host ("    {0}" -f $Text) -ForegroundColor Yellow }
    $pickHint = '↑↓ 이동 | Enter 선택 | Esc/q 추가 취소'

    Write-Host ("{0}ssh-config:$esc[0m Host 추가  {0}(별칭·주소에서 Enter = 취소)$esc[0m" -f $sub)

    while ($true) {
        $alias = & $ask '별칭'
        if (-not $alias) { return $null }
        $dup = $hosts | Where-Object { $_.Alias -ieq $alias } | Select-Object -First 1
        if (-not (Test-SshConfigAliasName $alias)) { & $warn '공백·와일드카드·따옴표·#은 쓸 수 없습니다.' }
        elseif ($dup) { & $warn ("이미 있는 Host입니다 ({0}:{1}). 고치려면 ssh-config -e {2}" -f $dup.Source, $dup.Line, $dup.Alias) }
        else { break }
    }

    $portOk = { param([string]$Text) $Text -match '^\d+$' -and [int64]$Text -ge 1 -and [int64]$Text -le 65535 }

    while ($true) {
        $addr = & $ask '주소 ([사용자@]주소[:포트])'
        if (-not $addr) { return $null }
        if ($addr -match '^(?:(?<user>[^@\s]+)@)?(?<host>[^@\s:]+)(?::(?<port>\d+))?$') {
            $hostValue = $Matches.host; $userValue = [string]$Matches.user; $portValue = [string]$Matches.port
            if (-not $portValue -or (& $portOk $portValue)) { break }
            & $warn '포트는 1~65535 숫자입니다.'
            continue
        }
        & $warn '형식: [사용자@]주소[:포트]  예) 10.0.0.5 / root@10.0.0.5 / root@10.0.0.5:2222'
    }

    if (-not $userValue) {
        while ($true) {
            $userValue = & $ask '사용자 (Enter: 넣지 않음)'
            if (-not $userValue -or $userValue -match '^[^@\s:]+$') { break }
            & $warn '사용자 이름에는 공백·@·:를 쓸 수 없습니다.'
        }
    }

    if (-not $portValue) {
        # Enter면 Port 줄을 넣지 않는다. 그때 ssh가 쓸 포트(Host * 등에 없으면 22)를 ssh -G로 알아내 [ ]로 보여준다.
        $fileArgs = if (Test-SshConfigIsDefault $ConfigPath) { @() } else { @('-F', $mainPath) }
        $effective = @(& ssh @fileArgs -G $alias 2>$null | Where-Object { $_ -match '^port\s+\d+$' } | Select-Object -First 1)
        $portDefault = if ($effective) { ($effective[0] -split '\s+')[1] } else { '22' }

        while ($true) {
            $answer = & $ask ("포트 [{0}]" -f $portDefault)
            if (-not $answer) { break }
            if (& $portOk $answer) { $portValue = $answer; break }
            & $warn '포트는 1~65535 숫자입니다.'
        }
    }

    # 키 파일: config가 있는 폴더(기본 ~/.ssh)의 파일 중 키가 아닌 것(*.pub·known_hosts·config 등)을 이름으로 거른 목록. 내용은 읽지 않는다.
    $keyDir = Split-Path -Parent $mainPath
    $homeFull = [IO.Path]::GetFullPath($HOME).TrimEnd('\')
    $toConfigPath = {
        param([string]$Full)
        if ($Full.StartsWith($homeFull + '\', [StringComparison]::OrdinalIgnoreCase)) { '~/' + $Full.Substring($homeFull.Length + 1).Replace('\', '/') } else { $Full }
    }
    $skip = '^(known_hosts.*|authorized_keys.*|config.*|environment|.*\.(pub|bak.*|old|txt|log|md))$'
    $keys = @(if (Test-Path -LiteralPath $keyDir) { Get-ChildItem -LiteralPath $keyDir -File | Where-Object { $_.Name -notmatch $skip } | Sort-Object Name })
    $keyRows = @('(넣지 않음)') + @($keys | ForEach-Object {
            "{0}{1}" -f $_.Name, $(if (Test-Path -LiteralPath ($_.FullName + '.pub')) { "  $sub(.pub 있음)" })
        }) + @('직접 입력...')

    $keyIndex = Select-TabPickerItem -Header ("Host 추가: {0} - 키 파일 ({1})" -f $alias, (& $toConfigPath $keyDir)) -Rows $keyRows -Hint $pickHint
    if ($keyIndex -lt 0) { return $null }
    $keyValue = if ($keyIndex -eq 0) { '' }
        elseif ($keyIndex -eq $keyRows.Count - 1) { & $ask '키 파일 경로' }
        else { & $toConfigPath $keys[$keyIndex - 1].FullName }
    if ($keyValue -and -not (Test-Path -LiteralPath (Expand-UserPath $keyValue))) { & $warn '이 PC에 없는 파일입니다 (그대로 넣습니다).' }
    Write-Host ("  키 파일: {0}" -f $(if ($keyValue) { $keyValue } else { '(넣지 않음)' }))

    # 그룹: 기본 config의 그룹 머리 목록. 새 그룹이면 -g 처럼 그룹 머리를 새로 만든다.
    $units = @((Get-SshConfigLayout -Doc (Read-SshConfigDoc -Path $mainPath)).Units)
    $groupNames = @($units | Where-Object { $_.Type -eq 'Banner' } | ForEach-Object { $_.Name })
    $groupOf = Get-SshConfigGroupOf $units
    $groupRows = @('(그룹 없음)') + @($groupNames | ForEach-Object {
            $name = $_
            "[{0}]  {1}Host {2}개" -f $name, $sub, @($groupOf.Values | Where-Object { $_ -eq $name }).Count
        }) + @('+ 새 그룹...')

    while ($true) {
        $groupIndex = Select-TabPickerItem -Header ("Host 추가: {0} - 그룹" -f $alias) -Rows $groupRows -Hint $pickHint
        if ($groupIndex -lt 0) { return $null }
        if ($groupIndex -eq 0) { $groupValue = ''; break }
        if ($groupIndex -le $groupNames.Count) { $groupValue = $groupNames[$groupIndex - 1]; break }

        $groupValue = & $ask '새 그룹 이름 (Enter: 목록으로)'
        if (-not $groupValue) { continue }
        # 추가는 그룹 이름을 일부만 맞아도 찾으므로, 기존 그룹 이름에 들어 있는 이름이면 그 그룹으로 들어간다 - 막는다.
        $same = @($groupNames | Where-Object { $_ -ieq $groupValue })
        if ($same) { $groupValue = $same[0]; break }
        $overlap = @($groupNames | Where-Object { $_ -like "*$groupValue*" })
        if (-not $overlap) { break }
        & $warn ("기존 그룹 [{0}]의 이름 일부라 그 그룹에 들어갑니다. 다른 이름을 쓰세요." -f ($overlap -join '], ['))
    }
    Write-Host ("  그룹: {0}" -f $(if ($groupValue) { "[$groupValue]" + $(if ($groupNames -notcontains $groupValue) { ' (새 그룹)' }) } else { '(그룹 없음)' }))

    $addrText = "{0}{1}{2}" -f $(if ($userValue) { "$userValue@" }), $hostValue, $(if ($portValue) { ":$portValue" })
    Write-Host ("  {0}→$esc[0m Host {1}  {2}" -f $sub, $alias, $addrText)
    if ((Read-Host '  추가할까요? (Y/n)') -match '^\s*(n|no)\s*$') { return $null }

    [pscustomobject]@{ Names = @($alias, $addrText); IdentityFile = $keyValue; Group = $groupValue }
}

function ssh-config {
    # ~/.ssh/config의 Host를 터미널에서 관리한다. 인자 없으면 목록(그룹별), -a 추가 / -e 수정 / -d 삭제(-g 그룹째, -Empty 빈 그룹) / -m 순서·그룹 정리 (-h 사용법)
    [CmdletBinding(DefaultParameterSetName = 'List')]
    param(
        [Parameter(ParameterSetName = 'List')][Alias('l')][switch]$List,
        [Parameter(ParameterSetName = 'Add')][Alias('a')][switch]$Add,
        [Parameter(ParameterSetName = 'Edit')][Alias('e')][switch]$Edit,
        [Parameter(ParameterSetName = 'Delete')][Alias('d')][switch]$Delete,
        [Parameter(ParameterSetName = 'Help')][Alias('h')][switch]$Help,
        [Parameter(ParameterSetName = 'Arrange')][Alias('m')][switch]$Arrange,

        [Parameter(Position = 0)][string[]]$Name,
        [Parameter(Position = 1, ValueFromRemainingArguments)][string[]]$Rest,

        [Parameter(ParameterSetName = 'Add')][Parameter(ParameterSetName = 'Edit')][Alias('n')][string]$HostName,
        [Parameter(ParameterSetName = 'Add')][Parameter(ParameterSetName = 'Edit')][Alias('u')][string]$User,
        [Parameter(ParameterSetName = 'Add')][Parameter(ParameterSetName = 'Edit')][Alias('p')][int]$Port,
        [Parameter(ParameterSetName = 'Add')][Parameter(ParameterSetName = 'Edit')][Alias('i')][string]$IdentityFile,
        [Parameter(ParameterSetName = 'Add')][Parameter(ParameterSetName = 'Edit')][Alias('o')][string[]]$Option,
        [Parameter(ParameterSetName = 'Add')][string]$From,
        [Parameter(ParameterSetName = 'List')][Parameter(ParameterSetName = 'Add')][Parameter(ParameterSetName = 'Delete')][Alias('g')][string]$Group,
        [Parameter(ParameterSetName = 'Delete')][switch]$Empty,
        [Parameter(ParameterSetName = 'Edit')][Alias('x')][string[]]$Unset,
        [Parameter(ParameterSetName = 'Edit')][Alias('rn')][string]$Rename,
        [Parameter(ParameterSetName = 'Delete')][Alias('y')][switch]$Yes,

        [string]$ConfigPath = "$HOME/.ssh/config"
    )

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"
    $names = @(@($Name) + @($Rest) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    if ($Help -or ($names.Count -eq 1 -and $names[0] -match '^(--?help|[-/]\?|/h)$')) {
        $usage = @(
            @('ssh-config [패턴]', 'Host 목록 - 그룹별 (별칭 하나를 정확히 주면 그 Host의 설정 전체)'),
            @('ssh-config -g <그룹>', '그 그룹의 Host만'),
            @('ssh-config -a <별칭> <[사용자@]주소[:포트]>', 'Host 추가 (옵션으로 사용자·포트·키 등 지정)'),
            @('ssh-config -a', 'Host 추가 - 별칭·주소(·사용자·포트)를 묻고 키 파일·그룹은 목록에서 고른다'),
            @('ssh-config -e <별칭> [옵션]', 'Host 수정 (옵션 없이 쓰면 항목마다 물어본다)'),
            @('ssh-config -d <별칭>... [-y]', 'Host 삭제 (확인 후, 여러 개는 공백·쉼표로. 그룹이 비면 그룹 머리도)'),
            @('ssh-config -d -g <그룹> [-y]', '그룹째 삭제 - 그 그룹의 Host 전부와 그룹 머리'),
            @('ssh-config -d -Empty [-y]', 'Host가 없는 빈 그룹 머리를 모두 삭제'),
            @('ssh-config -m', '순서·그룹 정리 화면 - 커서로 Host·그룹을 옮긴다')
        )
        $width = ($usage | ForEach-Object { Get-TextDisplayWidth $_[0] } | Measure-Object -Maximum).Maximum + 2

        for ($i = 0; $i -lt $usage.Count; $i++) {
            $lead = if ($i -eq 0) { '사용법: ' } else { '        ' }
            $pad = ' ' * ($width - (Get-TextDisplayWidth $usage[$i][0]))
            Write-Host ("{0}{1}{2}{3}" -f $lead, $usage[$i][0], $pad, $usage[$i][1]) -ForegroundColor Yellow
        }

        Write-Host "  옵션: -n 주소 / -u 사용자 / -p 포트 / -i 키파일 / -o 키=값 (여러 개는 쉼표) - -a, -e 공통" -ForegroundColor DarkCyan
        Write-Host "        -From <기존 별칭> (-a: 그 Host의 설정을 복사하고 주소만 새로) / -x 키 (-e: 항목 지우기) / -Rename 새별칭 (-e)" -ForegroundColor DarkCyan
        Write-Host "        -g 그룹 (-a: 그 그룹 끝에 넣고, 없는 그룹이면 그룹 머리를 새로 만든다. 생략하면 -From의 그룹)" -ForegroundColor DarkCyan
        Write-Host "  그룹 머리 = 주석 3줄(#####  /  # 이름  /  #####) 또는 1줄(######### 이름 #########). ssh는 주석이라 무시한다." -ForegroundColor DarkCyan
        Write-Host "  새 Host는 'Host *' 블록 앞에 넣는다 (ssh는 먼저 나온 값을 쓴다). 고치기 전에 config.bak-<시각>으로 백업(최근 5개)." -ForegroundColor DarkCyan
        Write-Host ("  파일: {0}   (별칭은 Tab 자동완성)" -f $ConfigPath) -ForegroundColor DarkCyan
        return
    }

    # 모르는 옵션(예: 예전 -rm)은 남은 인자로 들어와 별칭처럼 처리되므로 여기서 거절한다. (-y와 같이 쓰면 삭제가 돼 버린다)
    $unknown = @($names | Where-Object { $_.StartsWith('-') })
    if ($unknown) {
        Write-Error ("알 수 없는 옵션: {0}  (삭제는 -d, 사용법: ssh-config -h)" -f ($unknown -join ' '))
        return
    }

    $ErrorActionPreference = 'Stop'
    $lock = $null

    try {
        $mode = $PSCmdlet.ParameterSetName

        # 고치는 명령(-a/-e/-d/-m)은 읽기부터 저장까지 한 창씩 한다. 여러 창에서 동시에 고치면
        # 각자 읽은 내용으로 덮어써 앞 창의 추가·삭제가 사라진다. (-m·물어보는 -a/-e는 입력하는 동안에도 잡고 있으므로 넉넉히 기다린다)
        if ($mode -ne 'List') { $lock = Enter-FileLock 'ssh-config' -TimeoutSec 300 }

        switch ($mode) {
            'List' {
                $all = @(Get-SshConfigHosts -ConfigPath $ConfigPath)
                $pattern = if ($names.Count) { $names[0] } else { '' }

                # 별칭 하나를 정확히 주면 그 Host 블록을 그대로 보여준다.
                $exact = if ($pattern -and -not [System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($pattern)) {
                    $all | Where-Object { $_.Alias -ieq $pattern } | Select-Object -First 1
                }

                if ($exact) {
                    $doc = Read-SshConfigDoc -Path $exact.Source
                    $block = Get-SshConfigBlockFor -Doc $doc -Alias $exact.Alias

                    Write-Host ("{0}ssh-config:$esc[0m {1}{2}$esc[0m  {0}({3}:{4})$esc[0m" -f $sub, $head, $exact.Alias, $exact.Source, $exact.Line)
                    for ($i = $block.Start; $i -lt $block.BodyEnd; $i++) { Write-Host ("  {0}" -f $doc.Lines[$i]) }
                    Show-SshConfigEffective -ConfigPath $ConfigPath -Alias $exact.Alias
                    return
                }

                $shown = @(if (-not $pattern) { $all }
                    elseif ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($pattern)) { $all | Where-Object { $_.Alias -like $pattern } }
                    else { $all | Where-Object { $_.Alias -like "*$pattern*" } })

                # 그룹: 기본 config의 그룹 머리 주석 기준. Include된 파일의 Host는 그 파일 이름으로, 'Host *' 뒤의 Host는 따로 묶는다.
                $mainPath = [IO.Path]::GetFullPath((Expand-UserPath $ConfigPath))
                $layout = Get-SshConfigLayout -Doc (Read-SshConfigDoc -Path $mainPath)
                $groupOf = Get-SshConfigGroupOf $layout.Units
                $groupNames = @($layout.Units | Where-Object { $_.Type -eq 'Banner' } | ForEach-Object { $_.Name })

                foreach ($h in $all) {
                    $key = $h.Alias.ToLowerInvariant()
                    $g = if ($h.Source -ne $mainPath) { "Include: {0}" -f (Split-Path -Leaf $h.Source) }
                        elseif ($groupOf.ContainsKey($key)) { $groupOf[$key] }
                        else { 'Host * 뒤' }
                    Add-Member -InputObject $h -NotePropertyName Group -NotePropertyValue $g -Force
                }

                $grouped = $layout.HasBanners -or [bool]$Group
                $sections = @('') + $groupNames + @('Host * 뒤') + @($all | Where-Object { $_.Group -like 'Include: *' } | ForEach-Object { $_.Group } | Select-Object -Unique)

                if ($Group) {
                    $hit = @($groupNames | Where-Object { $_ -ieq $Group })
                    if (-not $hit) { $hit = @($groupNames | Where-Object { $_ -like "*$Group*" }) }
                    if (-not $hit) { throw ("없는 그룹입니다: {0}  (그룹: {1})" -f $Group, $(if ($groupNames) { $groupNames -join ', ' } else { '없음' })) }
                    $shown = @($shown | Where-Object { $hit -contains $_.Group })
                    $sections = $hit
                }

                $summary = if ($grouped) { " · 그룹 {0}개" -f $groupNames.Count } else { '' }
                Write-Host ("{0}ssh-config:$esc[0m {1}{2}$esc[0m  {0}(Host {3}개{4}{5})$esc[0m" -f $sub, $head, $ConfigPath, $shown.Count, $summary, $(if ($pattern) { " · '$pattern'" } else { '' }))

                if ($shown.Count -eq 0 -and -not $Group) {
                    $hint = if ($pattern) { '맞는 Host가 없습니다.' } else { '등록된 Host가 없습니다. 추가: ssh-config -a <별칭> <[사용자@]주소>' }
                    Write-Host ("  {0}" -f $hint) -ForegroundColor Yellow
                    return
                }

                $cols = @('별칭', '주소', '사용자', '포트', '키')
                $rows = @(foreach ($h in $shown) {
                        , @(@($h.Alias, $h.HostName, $h.User, $h.Port, $h.IdentityFile) | ForEach-Object { if ($_) { [string]$_ } else { '-' } })
                    })
                $widths = for ($c = 0; $c -lt $cols.Count; $c++) {
                    (@(Get-TextDisplayWidth $cols[$c]) + @($rows | ForEach-Object { Get-TextDisplayWidth $_[$c] }) | Measure-Object -Maximum).Maximum
                }
                $fmt = {
                    param($cells)
                    (@(for ($c = 0; $c -lt $cells.Count; $c++) {
                            if ($c -eq $cells.Count - 1) { $cells[$c] } else { $cells[$c] + (' ' * ($widths[$c] - (Get-TextDisplayWidth $cells[$c]) + 2)) }
                        }) -join '').TrimEnd()
                }

                if (-not $grouped) {
                    Write-Host ("  {0}{1}$esc[0m" -f $sub, (& $fmt $cols))
                    for ($r = 0; $r -lt $rows.Count; $r++) {
                        $note = ''
                        if ($shown[$r].Shared) { $note += '  (한 Host 줄에 여러 별칭)' }
                        if (-not (Test-SshConfigIsDefault $shown[$r].Source) -and $shown[$r].Source -ne $mainPath) { $note += ("  ({0})" -f (Split-Path -Leaf $shown[$r].Source)) }
                        Write-Host ("  {0}{1}{2}$esc[0m" -f (& $fmt $rows[$r]), $sub, $note)
                    }
                }
                else {
                    # 그룹마다 머리 한 줄 + Host들. 그룹 머리만 있고 Host가 없는 그룹도 보여준다(패턴으로 거를 때는 뺀다).
                    foreach ($sec in $sections) {
                        $members = @(for ($r = 0; $r -lt $rows.Count; $r++) { if ($shown[$r].Group -eq $sec) { $r } })
                        $isBanner = $groupNames -contains $sec
                        # 번호 0 하나만 든 배열 @(0)은 거짓으로 판정되므로 개수로 본다.
                        if ($members.Count -eq 0 -and (-not $isBanner -or $pattern)) { continue }

                        $title = if ($sec -eq '') { '(그룹 없음)' } elseif ($isBanner) { "[$sec]" } else { "($sec)" }
                        $color = if ($isBanner) { "$esc[1;33m" } else { $sub }
                        $count = if ($members.Count) { "{0}개" -f $members.Count } else { '비어 있음' }
                        Write-Host ("  {0}{1}$esc[0m  {2}{3}$esc[0m" -f $color, $title, $sub, $count)
                        # 열 이름은 그룹 머리 아래에 (Host가 있는 그룹마다).
                        if ($members.Count) { Write-Host ("    {0}{1}$esc[0m" -f $sub, (& $fmt $cols)) }

                        foreach ($r in $members) {
                            $note = if ($shown[$r].Shared) { '  (한 Host 줄에 여러 별칭)' } else { '' }
                            Write-Host ("    {0}{1}{2}$esc[0m" -f (& $fmt $rows[$r]), $sub, $note)
                        }
                    }
                }

                Write-Host ("  {0}'-' 는 그 Host에 적지 않은 항목 (Host * 같은 공통 블록이나 ssh 기본값을 쓴다). 자세히: ssh-config <별칭> / 순서·그룹 정리: ssh-config -m$esc[0m" -f $sub)
            }

            'Add' {
                # -a 뒤에 아무것도 없으면 항목마다 물어서 한 줄 입력과 같은 값으로 채운다.
                $addOptions = @('HostName', 'User', 'Port', 'IdentityFile', 'Option', 'From', 'Group')
                if ($names.Count -eq 0 -and -not @($addOptions | Where-Object { $PSBoundParameters.ContainsKey($_) })) {
                    $asked = Read-SshConfigAddAnswers -ConfigPath $ConfigPath
                    if (-not $asked) { Write-Host ("{0}취소했습니다.$esc[0m" -f $sub); return }
                    $names = $asked.Names
                    $IdentityFile = $asked.IdentityFile
                    $Group = $asked.Group
                }

                if ($names.Count -lt 1 -or -not (Test-SshConfigAliasName $names[0])) {
                    throw '추가할 별칭을 지정하세요 (공백·와일드카드·따옴표 불가). 사용법: ssh-config -h'
                }
                if ($names.Count -gt 2) { throw ("인자가 너무 많습니다: {0}" -f ($names[2..($names.Count - 1)] -join ' ')) }

                $alias = $names[0]
                $existing = Get-SshConfigHosts -ConfigPath $ConfigPath | Where-Object { $_.Alias -ieq $alias } | Select-Object -First 1
                if ($existing) { throw ("이미 있는 Host입니다: {0} ({1}:{2}) - 고치려면 ssh-config -e {0}" -f $existing.Alias, $existing.Source, $existing.Line) }

                # 주소는 둘째 인자 [사용자@]주소[:포트] 또는 -n. 둘 다 있으면 -n이 이긴다.
                $target = @{ User = ''; Host = ''; Port = '' }
                if ($names.Count -eq 2) {
                    if ($names[1] -notmatch '^(?:(?<user>[^@\s]+)@)?(?<host>[^@\s:]+)(?::(?<port>\d+))?$') { throw ("주소 형식을 알 수 없습니다: {0} ([사용자@]주소[:포트])" -f $names[1]) }
                    $target.User = $Matches.user; $target.Host = $Matches.host; $target.Port = $Matches.port
                }

                $hostValue = if ($HostName) { $HostName } else { $target.Host }
                if (-not $hostValue) { throw '주소를 지정하세요: ssh-config -a <별칭> <[사용자@]주소[:포트]>' }

                # 넣을 설정을 순서대로 모은다. -From이면 그 Host의 설정(주소 제외)을 그대로 가져온다.
                $pairs = [System.Collections.Generic.List[object]]::new()
                $pairs.Add([pscustomobject]@{ Key = 'HostName'; Value = $hostValue })

                if ($From) {
                    $src = Get-SshConfigHosts -ConfigPath $ConfigPath | Where-Object { $_.Alias -ieq $From } | Select-Object -First 1
                    if (-not $src) { throw ("복사할 Host가 없습니다: {0}" -f $From) }

                    $srcDoc = Read-SshConfigDoc -Path $src.Source
                    $srcBlock = Get-SshConfigBlockFor -Doc $srcDoc -Alias $src.Alias
                    for ($i = $srcBlock.Start + 1; $i -lt $srcBlock.BodyEnd; $i++) {
                        $kv = Get-SshConfigKeyLine $srcDoc.Lines[$i]
                        if ($kv -and $kv.Key -ine 'HostName') { $pairs.Add([pscustomobject]@{ Key = $kv.Key; Value = $kv.Value }) }
                    }
                }

                $setPair = {
                    param([string]$Key, [string]$Value)
                    $hit = -1
                    for ($n = $pairs.Count - 1; $n -ge 1; $n--) {
                        if ($pairs[$n].Key -ieq $Key) {
                            if ($hit -ge 0) { $pairs.RemoveAt($hit) }
                            $hit = $n
                        }
                    }
                    if ($hit -ge 0) { $pairs[$hit] = [pscustomobject]@{ Key = $pairs[$hit].Key; Value = $Value } }
                    else { $pairs.Add([pscustomobject]@{ Key = $Key; Value = $Value }) }
                }

                $userValue = if ($User) { $User } else { $target.User }
                $portValue = if ($PSBoundParameters.ContainsKey('Port')) { [string]$Port } else { $target.Port }
                if ($userValue) { & $setPair 'User' $userValue }
                if ($portValue) { & $setPair 'Port' $portValue }
                if ($IdentityFile) { & $setPair 'IdentityFile' $IdentityFile }

                foreach ($text in @($Option)) {
                    if (-not $text) { continue }
                    $opt = ConvertFrom-SshConfigOption $text
                    if (-not $opt) { throw ("-o 는 키=값 꼴이어야 합니다: {0}" -f $text) }
                    & $setPair $opt.Key $opt.Value
                }

                $doc = Read-SshConfigDoc -Path ([IO.Path]::GetFullPath((Expand-UserPath $ConfigPath)))
                $indent = Get-SshConfigIndent -Doc $doc -Block $null
                $newLines = @("Host $alias") + @($pairs | ForEach-Object { "{0}{1} {2}" -f $indent, $_.Key, (Format-SshConfigValue $_.Value) })

                # 넣을 자리: 그룹을 주면(-g, 없으면 -From의 그룹) 그 그룹 끝. 그룹을 안 주면 첫 그룹 머리 앞(= 그룹 없는 Host들 끝),
                # 그룹 머리가 하나도 없으면 'Host *'·Match 앞(그 위 설명 주석보다 앞). ssh는 먼저 나온 값을 쓰므로 공통 블록보다 앞이어야 한다.
                $layout = Get-SshConfigLayout -Doc $doc
                $units = @($layout.Units)
                $banners = @($units | Where-Object { $_.Type -eq 'Banner' })

                $targetGroup = $Group
                if (-not $targetGroup -and $From) {
                    $fromGroup = (Get-SshConfigGroupOf $units)[$From.ToLowerInvariant()]
                    if ($fromGroup) { $targetGroup = $fromGroup }
                }

                $placed = ''

                if ($targetGroup) {
                    # 그룹 이름은 정확히 같은 것, 없으면 일부만 맞는 것이 하나일 때 그것. 그래도 없으면 새 그룹을 만든다.
                    $match = @($banners | Where-Object { $_.Name -ieq $targetGroup })
                    if (-not $match) { $match = @($banners | Where-Object { $_.Name -like "*$targetGroup*" }) }

                    if ($match.Count -eq 1) {
                        $bi = [array]::IndexOf($units, $match[0])
                        $end = Get-SshConfigUnitRange $units $bi
                        $gap = if ($end -eq $bi + 1) { $layout.BannerGap } else { 1 }
                        Add-SshConfigLinesAt -Doc $doc -At $units[$end - 1].EndLine -Lines $newLines -Gap $gap
                        $placed = "그룹 [{0}]" -f $match[0].Name
                    }
                    elseif ($match.Count -gt 1) {
                        throw ("그룹 이름이 여럿과 맞습니다: {0} - 정확한 이름을 주세요." -f (($match | ForEach-Object { $_.Name }) -join ', '))
                    }
                    else {
                        $banner = New-SshConfigBannerLines -Name $targetGroup -Style $layout.Style -Width $layout.Width
                        $chunk = @($banner) + @(for ($k = 0; $k -lt $layout.BannerGap; $k++) { '' }) + @($newLines)
                        Add-SshConfigLinesAt -Doc $doc -At $layout.RegionEnd -Lines $chunk
                        $placed = "새 그룹 [{0}]" -f $targetGroup
                    }
                }
                elseif ($banners) {
                    Add-SshConfigLinesAt -Doc $doc -At $banners[0].StartLine -Lines $newLines
                    $placed = '그룹 없음'
                }
                else {
                    Add-SshConfigLinesAt -Doc $doc -At $layout.RegionEnd -Lines $newLines
                }

                $backup = Save-SshConfigDoc -Doc $doc
                $where = if ($placed) { "  [$placed]" } else { '' }
                Write-Host ("Host를 추가했습니다: {0}{1}$esc[0m{2}  {3}{4}$esc[0m" -f $head, $alias, $where, $sub, $(if ($backup) { "(백업: $backup)" } else { "(새 파일: $($doc.Path))" })) -ForegroundColor Green
                $newLines | ForEach-Object { Write-Host ("  {0}" -f $_) }
                Show-SshConfigEffective -ConfigPath $ConfigPath -Alias $alias -Backup $backup
                Clear-SshConfigCache -Alias $alias
            }

            'Arrange' {
                # 기본 config 안의 Host·그룹만 옮긴다 (Include된 파일, 'Host *'·Match부터 끝은 자리 고정).
                $doc = Read-SshConfigDoc -Path ([IO.Path]::GetFullPath((Expand-UserPath $ConfigPath)))
                if (Invoke-SshConfigArrange -Doc $doc) {
                    $backup = Save-SshConfigDoc -Doc $doc
                    Write-Host ("순서·그룹을 저장했습니다.  {0}(백업: {1})$esc[0m" -f $sub, $backup) -ForegroundColor Green
                    ssh-config -ConfigPath $ConfigPath
                }
            }

            'Edit' {
                if ($names.Count -ne 1) { throw '수정할 별칭 하나를 지정하세요. 사용법: ssh-config -h' }

                $found = Get-SshConfigHosts -ConfigPath $ConfigPath | Where-Object { $_.Alias -ieq $names[0] } | Select-Object -First 1
                if (-not $found) { throw ("없는 Host입니다: {0} (목록: ssh-config)" -f $names[0]) }

                $alias = $found.Alias
                $doc = Read-SshConfigDoc -Path $found.Source

                # 바꿀 항목을 모은다. 아무것도 주지 않으면 항목마다 물어본다.
                $sets = [ordered]@{}
                $unsets = @()

                if ($PSBoundParameters.ContainsKey('HostName')) { $sets['HostName'] = $HostName }
                if ($PSBoundParameters.ContainsKey('User')) { $sets['User'] = $User }
                if ($PSBoundParameters.ContainsKey('Port')) { $sets['Port'] = [string]$Port }
                if ($PSBoundParameters.ContainsKey('IdentityFile')) { $sets['IdentityFile'] = $IdentityFile }

                foreach ($text in @($Option)) {
                    if (-not $text) { continue }
                    $opt = ConvertFrom-SshConfigOption $text
                    if (-not $opt) { throw ("-o 는 키=값 꼴이어야 합니다: {0}" -f $text) }
                    $sets[$opt.Key] = $opt.Value
                }

                foreach ($key in @($Unset | Where-Object { $_ })) {
                    if ($key -notmatch '^[A-Za-z][A-Za-z0-9]*$') { throw ("지울 항목 이름이 이상합니다: {0}" -f $key) }
                    $unsets += $key
                }

                if ($Rename -and -not (Test-SshConfigAliasName $Rename)) { throw ("새 별칭으로 쓸 수 없는 이름입니다: {0}" -f $Rename) }
                if ($Rename -and $Rename -ine $alias) {
                    $dup = Get-SshConfigHosts -ConfigPath $ConfigPath | Where-Object { $_.Alias -ieq $Rename } | Select-Object -First 1
                    if ($dup) { throw ("이미 있는 Host입니다: {0}" -f $dup.Alias) }
                }

                $block = Get-SshConfigBlockFor -Doc $doc -Alias $alias

                # 한 Host 줄에 별칭이 여럿이면(Host a b) 값을 바꾸면 함께 바뀐다 - 이름 바꾸기만 한다. (물어보기 전에 먼저 거른다)
                $shared = $block.Patterns.Count -gt 1
                if ($shared -and -not $Rename -and $sets.Count -eq 0 -and $unsets.Count -eq 0) {
                    throw ("이 Host 줄에는 다른 별칭도 함께 있습니다 ({0}). 값을 바꾸면 모두 바뀌므로 여기서는 고치지 않습니다 ({1}:{2}). 이름만 바꾸려면 -Rename." -f ($block.Patterns -join ' '), $found.Source, $found.Line)
                }

                if ($sets.Count -eq 0 -and $unsets.Count -eq 0 -and -not $Rename) {
                    Write-Host ("{0}ssh-config:$esc[0m {1}{2}$esc[0m 수정  {0}(Enter: 그대로 / - : 지우기)$esc[0m" -f $sub, $head, $alias)

                    foreach ($field in @(@('HostName', '주소'), @('User', '사용자'), @('Port', '포트'), @('IdentityFile', '키 파일'))) {
                        $current = Get-SshConfigBlockValue -Doc $doc -Block $block -Key $field[0]
                        $answer = Read-Host ("  {0} [{1}]" -f $field[1], $(if ($current) { $current } else { '-' }))
                        $answer = ([string]$answer).Trim()

                        if (-not $answer) { continue }
                        if ($answer -eq '-') {
                            if ($field[0] -eq 'HostName') { Write-Host '    주소는 지울 수 없습니다 - 그대로 둡니다.' -ForegroundColor Yellow; continue }
                            if ($current) { $unsets += $field[0] }
                            continue
                        }
                        if ($field[0] -eq 'Port' -and $answer -notmatch '^\d+$') { Write-Host '    포트는 숫자여야 합니다 - 그대로 둡니다.' -ForegroundColor Yellow; continue }
                        if ($answer -ne $current) { $sets[$field[0]] = $answer }
                    }

                    if ($sets.Count -eq 0 -and $unsets.Count -eq 0) { Write-Host '바뀐 것이 없습니다.' -ForegroundColor DarkCyan; return }
                }

                if ($shared -and ($sets.Count -or $unsets.Count)) {
                    throw ("이 Host 줄에는 다른 별칭도 함께 있습니다 ({0}). 값을 바꾸면 모두 바뀌므로 여기서는 고치지 않습니다 ({1}:{2})." -f ($block.Patterns -join ' '), $found.Source, $found.Line)
                }

                $changes = @()

                foreach ($key in $sets.Keys) {
                    Set-SshConfigKey -Doc $doc -Block (Get-SshConfigBlockFor -Doc $doc -Alias $alias) -Key $key -Value $sets[$key]
                    $changes += ("{0} = {1}" -f $key, $sets[$key])
                }

                foreach ($key in $unsets) {
                    $count = Remove-SshConfigKey -Doc $doc -Block (Get-SshConfigBlockFor -Doc $doc -Alias $alias) -Key $key
                    if ($count) { $changes += ("{0} 지움" -f $key) } else { Write-Host ("  {0} 항목은 원래 없습니다." -f $key) -ForegroundColor Yellow }
                }

                if ($Rename -and $Rename -cne $alias) {
                    $block = Get-SshConfigBlockFor -Doc $doc -Alias $alias
                    $tokens = @($block.Patterns | ForEach-Object { if ($_ -ieq $alias) { $Rename } else { $_ } })
                    $doc.Lines[$block.Start] = "{0}{1} {2}" -f $block.Indent, $block.Keyword, ($tokens -join ' ')
                    $changes += ("별칭 {0} -> {1}" -f $alias, $Rename)
                }

                if (-not $changes) { Write-Host '바뀐 것이 없습니다.' -ForegroundColor DarkCyan; return }

                $backup = Save-SshConfigDoc -Doc $doc
                $finalName = if ($Rename) { $Rename } else { $alias }

                Write-Host ("Host를 수정했습니다: {0}{1}$esc[0m  {2}(백업: {3})$esc[0m" -f $head, $finalName, $sub, $backup) -ForegroundColor Green
                $changes | ForEach-Object { Write-Host ("  {0}" -f $_) }
                Show-SshConfigEffective -ConfigPath $ConfigPath -Alias $finalName -Backup $backup
                Clear-SshConfigCache -Alias @($alias, $Rename)
            }

            'Delete' {
                # 쉼표로 묶어 줘도 되게 한 번 더 나눈다.
                # -y·-Empty는 삭제 전용이라 -d 없이 써도 PowerShell이 삭제로 고른다 (ssh-config -g X -y 가 그룹째 지워지는 것을 막는다).
                if (-not $Delete) { throw '삭제는 -d 를 함께 주세요. 사용법: ssh-config -h' }

                $wanted = @($names | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
                if ($Group -and $Empty) { throw '-g 와 -Empty 는 함께 쓰지 않습니다. 사용법: ssh-config -h' }
                if (($Group -or $Empty) -and $wanted) { throw ("-{0} 는 별칭과 함께 쓰지 않습니다: {1}" -f $(if ($Group) { 'g' } else { 'Empty' }), ($wanted -join ', ')) }
                if (-not $wanted -and -not $Group -and -not $Empty) { throw '삭제할 별칭을 지정하세요 (그룹째: -d -g <그룹>, 빈 그룹 머리: -d -Empty). 사용법: ssh-config -h' }

                # 그룹째 삭제(-g) / 빈 그룹 머리 정리(-Empty): 그룹은 기본 config의 주석 배너라 그 파일만 고친다.
                if ($Group -or $Empty) {
                    $mainPath = [IO.Path]::GetFullPath((Expand-UserPath $ConfigPath))
                    if (-not (Test-Path -LiteralPath $mainPath)) { throw "config 파일이 없습니다: $mainPath" }
                    $doc = Read-SshConfigDoc -Path $mainPath
                    $units = (Get-SshConfigLayout -Doc $doc).Units
                    $groupNames = @($units | Where-Object { $_.Type -eq 'Banner' } | ForEach-Object { $_.Name })

                    if ($Empty) {
                        $emptyUnits = @(Get-SshConfigEmptyBanners $units)
                        if (-not $emptyUnits) { Write-Host '빈 그룹이 없습니다.' -ForegroundColor DarkGray; return }

                        Write-Host ("{0}ssh-config:$esc[0m 지울 빈 그룹 머리 {1}개" -f $sub, $emptyUnits.Count)
                        foreach ($u in $emptyUnits) { Write-Host ("  {0}[{1}]$esc[0m  {2}(비어 있음)$esc[0m" -f $head, $u.Name, $sub) }

                        if (-not $Yes) {
                            $answer = Read-Host '빈 그룹 머리를 삭제할까요? (y/N)'
                            if ($answer -notmatch '^(y|yes)$') { Write-Host '취소했습니다.' -ForegroundColor DarkGray; return }
                        }

                        Remove-SshConfigLineRanges -Doc $doc -Ranges @($emptyUnits | ForEach-Object { [pscustomobject]@{ Start = $_.StartLine; End = $_.EndLine } })
                        $backup = Save-SshConfigDoc -Doc $doc
                        Write-Host ("빈 그룹 머리를 지웠습니다: {0}  {1}(백업: {2})$esc[0m" -f (($emptyUnits | ForEach-Object { $_.Name }) -join ', '), $sub, $backup) -ForegroundColor Green
                        return
                    }

                    $hit = @($groupNames | Where-Object { $_ -ieq $Group })
                    if (-not $hit) { $hit = @($groupNames | Where-Object { $_ -like "*$Group*" }) }
                    if (-not $hit) { throw ("없는 그룹입니다: {0}  (그룹: {1})" -f $Group, $(if ($groupNames) { $groupNames -join ', ' } else { '없음' })) }
                    if ($hit.Count -gt 1) { throw ("여러 그룹과 맞습니다: {0} - 정확한 이름을 주세요" -f ($hit -join ', ')) }

                    $at = -1
                    for ($i = 0; $i -lt $units.Count; $i++) { if ($units[$i].Type -eq 'Banner' -and $units[$i].Name -eq $hit[0]) { $at = $i; break } }
                    $end = Get-SshConfigUnitRange $units $at
                    $members = @(for ($i = $at + 1; $i -lt $end; $i++) { $units[$i] })

                    Write-Host ("{0}ssh-config:$esc[0m 삭제할 그룹 {1}[{2}]$esc[0m  {0}(Host {3}개 - 그룹 머리와 Host 바로 위 주석도 함께)$esc[0m" -f $sub, $head, $hit[0], $members.Count)
                    foreach ($m in $members) {
                        Write-Host ("  {0}{1}$esc[0m  {2}{3}$esc[0m" -f $head, $m.Name, $sub, $(if ($m.HostName) { $m.HostName } else { '-' }))
                    }
                    if (-not $members) { Write-Host ("  {0}(비어 있음)$esc[0m" -f $sub) }

                    if (-not $Yes) {
                        $answer = Read-Host '그룹과 그 Host를 모두 삭제할까요? (y/N)'
                        if ($answer -notmatch '^(y|yes)$') { Write-Host '취소했습니다.' -ForegroundColor DarkGray; return }
                    }

                    Remove-SshConfigLineRanges -Doc $doc -Ranges @([pscustomobject]@{ Start = $units[$at].StartLine; End = $units[$end - 1].EndLine })
                    $backup = Save-SshConfigDoc -Doc $doc
                    Write-Host ("그룹을 삭제했습니다: [{0}] Host {1}개  {2}(백업: {3})$esc[0m" -f $hit[0], $members.Count, $sub, $backup) -ForegroundColor Green
                    Clear-SshConfigCache -Alias @($members | ForEach-Object { $_.Patterns })
                    return
                }

                $all = @(Get-SshConfigHosts -ConfigPath $ConfigPath)
                $targets = @(foreach ($w in $wanted) {
                        $hit = $all | Where-Object { $_.Alias -ieq $w } | Select-Object -First 1
                        if ($hit) { $hit } else { Write-Warning ("없는 Host라 건너뜀: {0}" -f $w) }
                    })
                if (-not $targets) { return }

                Write-Host ("{0}ssh-config:$esc[0m 삭제할 Host {1}개" -f $sub, $targets.Count)
                foreach ($t in $targets) {
                    $note = if ($t.Shared) { '  (같은 Host 줄의 다른 별칭은 남긴다)' } else { '' }
                    Write-Host ("  {0}{1}$esc[0m  {2}{3}{4}$esc[0m" -f $head, $t.Alias, $sub, $(if ($t.HostName) { $t.HostName } else { '-' }), $note)
                }

                # 이번 삭제로 Host가 모두 빠지는 그룹은 그룹 머리도 지운다 (원래 비어 있던 그룹은 그대로).
                $mainPath = [IO.Path]::GetFullPath((Expand-UserPath $ConfigPath))
                $emptied = @()
                if (Test-Path -LiteralPath $mainPath) {
                    $units = (Get-SshConfigLayout -Doc (Read-SshConfigDoc -Path $mainPath)).Units
                    $gone = @{}
                    foreach ($t in $targets | Where-Object { $_.Source -eq $mainPath }) { $gone[$t.Alias.ToLowerInvariant()] = $true }

                    for ($i = 0; $i -lt $units.Count; $i++) {
                        if ($units[$i].Type -ne 'Banner') { continue }
                        $members = @(for ($j = $i + 1; $j -lt (Get-SshConfigUnitRange $units $i); $j++) { $units[$j] })
                        if (-not $members) { continue }
                        $left = @($members | Where-Object { @($_.Patterns | Where-Object { -not $gone.ContainsKey($_.ToLowerInvariant()) }).Count })
                        if (-not $left) { $emptied += $units[$i].Name }
                    }
                }
                foreach ($g in $emptied) { Write-Host ("  {0}그룹 [{1}] 이 비게 되어 그룹 머리도 지웁니다$esc[0m" -f $sub, $g) }

                if (-not $Yes) {
                    $answer = Read-Host '삭제할까요? (y/N)'
                    if ($answer -notmatch '^(y|yes)$') { Write-Host '취소했습니다.' -ForegroundColor DarkGray; return }
                }

                # ($group 이라 쓰면 -Group 매개변수와 같은 변수가 된다)
                foreach ($fileGroup in @($targets | Group-Object Source)) {
                    $doc = Read-SshConfigDoc -Path $fileGroup.Name

                    foreach ($t in $fileGroup.Group) {
                        $block = Get-SshConfigBlockFor -Doc $doc -Alias $t.Alias
                        if (-not $block) { continue }

                        if ($block.Patterns.Count -gt 1) {
                            # 다른 별칭과 같이 쓰는 줄이면 이 별칭만 줄에서 뺀다.
                            $tokens = @($block.Patterns | Where-Object { $_ -ine $t.Alias })
                            $doc.Lines[$block.Start] = "{0}{1} {2}" -f $block.Indent, $block.Keyword, ($tokens -join ' ')
                            continue
                        }

                        $doc.Lines.RemoveRange($block.Start, $block.BodyEnd - $block.Start)
                        Remove-SshConfigBlankRun -Doc $doc -At $block.Start
                    }

                    $removedBanners = @()
                    if ($emptied -and $fileGroup.Name -eq $mainPath) {
                        $removedBanners = @(Get-SshConfigEmptyBanners (Get-SshConfigLayout -Doc $doc).Units | Where-Object { $emptied -contains $_.Name })
                        Remove-SshConfigLineRanges -Doc $doc -Ranges @($removedBanners | ForEach-Object { [pscustomobject]@{ Start = $_.StartLine; End = $_.EndLine } })
                    }

                    $backup = Save-SshConfigDoc -Doc $doc
                    $bannerNote = if ($removedBanners) { "  (빈 그룹 머리도 지움: {0})" -f (($removedBanners | ForEach-Object { $_.Name }) -join ', ') } else { '' }
                    Write-Host ("삭제했습니다: {0}{1}  {2}(백업: {3})$esc[0m" -f (($fileGroup.Group | ForEach-Object { $_.Alias }) -join ', '), $bannerNote, $sub, $backup) -ForegroundColor Green
                }

                Clear-SshConfigCache -Alias @($targets | ForEach-Object { $_.Alias })
            }
        }
    }
    catch { Write-Error -Message $_.Exception.Message -ErrorAction Continue }
    finally { Exit-FileLock $lock }
}

# ssh-config 별칭 Tab 자동완성 (목록·수정·삭제할 Host, -From으로 복사할 Host). config 파싱만, 네트워크 조회 없음.
$sshConfigAliasCompleter = {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    # 추가할 때의 별칭·주소는 새 이름이라 기존 별칭을 보여줄 이유가 없다 (-From만 기존 별칭).
    if ($fakeBoundParameters.ContainsKey('Add') -and $parameterName -ne 'From') { return }

    $path = if ($fakeBoundParameters.ContainsKey('ConfigPath')) { [string]$fakeBoundParameters['ConfigPath'] } else { "$HOME/.ssh/config" }
    if (-not (Test-Path -LiteralPath (Expand-UserPath $path))) { return }

    $word = $wordToComplete.Trim("'`"")
    $seen = @{}

    foreach ($entry in Get-SshAliasesFromConfigFile -Path $path -Visited @{}) {
        $key = $entry.Alias.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true

        if ($word -and -not $entry.Alias.StartsWith($word, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        [System.Management.Automation.CompletionResult]::new($entry.Alias, $entry.Alias, 'ParameterValue', $entry.Alias)
    }
}

Register-ArgumentCompleter -CommandName ssh-config -ParameterName Name -ScriptBlock $sshConfigAliasCompleter
Register-ArgumentCompleter -CommandName ssh-config -ParameterName Rest -ScriptBlock $sshConfigAliasCompleter
Register-ArgumentCompleter -CommandName ssh-config -ParameterName From -ScriptBlock $sshConfigAliasCompleter
Register-ArgumentCompleter -CommandName ssh-config -ParameterName Group -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $path = if ($fakeBoundParameters.ContainsKey('ConfigPath')) { [string]$fakeBoundParameters['ConfigPath'] } else { "$HOME/.ssh/config" }
    $full = [IO.Path]::GetFullPath((Expand-UserPath $path))
    if (-not (Test-Path -LiteralPath $full)) { return }

    $word = $wordToComplete.Trim("'`"")
    $layout = Get-SshConfigLayout -Doc (Read-SshConfigDoc -Path $full)
    foreach ($u in $layout.Units) {
        if ($u.Type -ne 'Banner' -or ($word -and $u.Name -notlike "*$word*")) { continue }
        $text = if ($u.Name -match '\s') { "'" + $u.Name + "'" } else { $u.Name }
        [System.Management.Automation.CompletionResult]::new($text, $u.Name, 'ParameterValue', $u.Name)
    }
}
Remove-Variable -Name sshConfigAliasCompleter

#########################################################
# ssh config 편집 (ssh-config) 영역 End
#########################################################


#########################################################
# SCP 파일 전송 / 원격 조회 (up/dn/rr/rl/rt/rs) 영역 Start
#########################################################

function Test-ScpReady {
    # fnc-ignore
    # up/dn/rr/rl 실행 전 scp 존재 여부와 $SV 계열(-RequireDst면 $DST 계열까지) 설정 여부를 확인한다.
    param([switch]$RequireDst)

    if (-not (Get-Command scp -ErrorAction SilentlyContinue)) {
        Write-Error "scp 명령을 찾지 못했습니다. OpenSSH Client가 설치되어 있어야 합니다."
        return $false
    }

    $names = @('SV', 'SVIP', 'SVPORT')
    if ($RequireDst) { $names += 'DST', 'DSTIP', 'DSTPORT' }

    foreach ($name in $names) {
        $var = Get-Variable $name -Scope Global -ErrorAction SilentlyContinue

        if (-not $var -or [string]::IsNullOrWhiteSpace([string]$var.Value)) {
            $hint = if ($name.StartsWith('DST')) { 'sd로 대상 서버를' } else { 'ss로 서버를' }
            Write-Host ("`${0}가 설정되지 않았습니다. 먼저 {1} 선택해 주세요." -f $name, $hint) -ForegroundColor Yellow
            return $false
        }
    }

    return $true
}

function set-svdir
{
    # 원격 작업 디렉터리($SVDIR)를 지정한다. up/dn/rr/rl의 상대 경로 기준이 된다. (축약: sw, -c: 해제 = xw)
    param(
        [Parameter(Position = 0)]
        [string]$Path,

        [Alias('c')]
        [switch]$Clear
    )

    if ($Clear) {
        Remove-Variable 'SVDIR' -Scope Global -ErrorAction SilentlyContinue
        Remove-Item 'Env:OMP_SVDIR' -ErrorAction SilentlyContinue
        Write-Host "원격 작업 디렉터리를 해제했습니다. (기준: 원격 홈)" -ForegroundColor Green
        return
    }

    # 인자 없이 부르면 현재 값을 보여준다 (설정 전이면 사용법).
    if ([string]::IsNullOrWhiteSpace($Path)) {
        if ([string]::IsNullOrWhiteSpace($global:SVDIR)) {
            Write-Host "사용법: sw <원격 디렉터리>   (Tab 자동완성 지원, 해제: xw)" -ForegroundColor Yellow
            Write-Host "  설정하면 up/dn/rr/rl의 상대 경로가 이 디렉터리 기준으로 해석됩니다." -ForegroundColor DarkCyan
        }
        else {
            Write-Host ("현재 원격 작업 디렉터리: {0}:{1}" -f $global:SV, $global:SVDIR) -ForegroundColor Green
        }
        return
    }

    if (-not (Test-ScpReady)) { return }

    # 없는 경로를 잡아두면 이후 전송이 조용히 실패하므로 미리 확인한다.
    $target = $Path.TrimEnd('/')
    if ([string]::IsNullOrEmpty($target)) { $target = '/' }

    if ($target -eq '~') {
        $remoteTest = 'test -d "$HOME"'
    }
    elseif ($target.StartsWith('~/')) {
        $remoteTest = 'test -d "$HOME/' + $target.Substring(2) + '"'
    }
    else {
        $remoteTest = 'test -d "' + $target + '"'
    }

    & ssh -o BatchMode=yes -o ConnectTimeout=3 -o RemoteCommand=none -o RequestTTY=no -p $global:SVPORT $global:SV $remoteTest 2>$null

    if ($LASTEXITCODE -ne 0) {
        Write-Error ("원격 디렉터리를 찾지 못했습니다: {0}:{1}" -f $global:SV, $target)
        return
    }

    Set-Variable -Name 'SVDIR' -Value $target -Scope Global
    Set-Item -Path 'Env:OMP_SVDIR' -Value $target
    Write-Host ("원격 작업 디렉터리 설정: {0}:{1}" -f $global:SV, $target) -ForegroundColor Green
}

function sw {
    # alias-fn: 원격 작업 디렉터리($SVDIR)를 지정한다. (= set-svdir, 해제는 xw)
    param([Parameter(Position = 0)][string]$Path)
    set-svdir -Path $Path
}

function xw {
    # alias-fn: 원격 작업 디렉터리($SVDIR)를 해제한다. (= set-svdir -c)
    set-svdir -Clear
}

function Resolve-SvRemotePath {
    # fnc-ignore
    # $SVDIR이 설정돼 있으면 상대 경로를 그 디렉터리 기준으로 바꾼다.
    # /나 ~로 시작하는 경로는 그대로 두어 SVDIR을 벗어나는 탈출구로 쓴다.
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($global:SVDIR)) {
        if ([string]::IsNullOrWhiteSpace($Path)) { return '~/' }
        return $Path
    }

    # SVDIR이 '/' 하나면 TrimEnd 결과가 빈 문자열이 되어 그대로 루트 기준이 된다.
    $base = ([string]$global:SVDIR).TrimEnd('/')

    if ([string]::IsNullOrWhiteSpace($Path)) { return "$base/" }
    if ($Path.StartsWith('/') -or $Path.StartsWith('~')) { return $Path }

    return "$base/$Path"
}

function Resolve-LocalPathList {
    # fnc-ignore
    # 쉼표로 나열한 로컬 경로(와일드카드 포함)를 실제 경로 목록으로 펼친다. 하나라도 없으면 알리고 $null을 돌려준다. (up/md5 공용)
    param([string[]]$Path)

    $resolved = [System.Collections.Generic.List[string]]::new()

    foreach ($item in @($Path)) {
        # PowerShell은 글롭을 자동 확장하지 않으므로, 와일드카드면 여기서 직접 확장한다.
        if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($item)) {
            $found = @(Resolve-Path -Path $item -ErrorAction SilentlyContinue | ForEach-Object { $_.Path })

            if ($found.Count -eq 0) {
                Write-Error ("패턴과 일치하는 로컬 파일이 없습니다: {0}" -f $item)
                return $null
            }

            foreach ($one in $found) { if (-not $resolved.Contains($one)) { $resolved.Add($one) } }
        }
        else {
            if (-not (Test-Path -LiteralPath $item)) {
                Write-Error ("로컬 경로를 찾지 못했습니다: {0}" -f $item)
                return $null
            }

            $one = (Resolve-Path -LiteralPath $item).Path
            if (-not $resolved.Contains($one)) { $resolved.Add($one) }
        }
    }

    # 하나여도 배열로 돌려준다 (호출하는 쪽이 [0]과 .Count를 그대로 쓴다).
    , $resolved.ToArray()
}

function up # scp local -> remote ($SV), 와일드카드(*.tar 등)·쉼표로 여러 개(a,b,c) 지원
{
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string[]]$LocalPath,

        [Parameter(Position = 1)]
        [string]$RemotePath = ''
    )

    if (-not (Test-ScpReady)) { return }

    # 대상 경로를 생략하면 $SVDIR(미설정이면 원격 홈)로 올린다.
    $RemotePath = Resolve-SvRemotePath -Path $RemotePath

    # 여러 개는 쉼표로 나열한다 (up a,b,c [원격]). 공백으로 나열하면 둘째 인자는 지금처럼 원격 경로다.
    # 매칭된 모든 항목을 한 번의 scp 호출로 보낸다.
    $resolved = Resolve-LocalPathList -Path $LocalPath
    if ($null -eq $resolved) { return }

    # $SV는 ssh config 별칭이므로 User/IdentityFile은 config에서 가져오고 포트만 명시한다.
    $scpArgs = @('-P', $global:SVPORT)

    # 보낼 항목 중 디렉터리가 하나라도 있으면 -r을 붙인다.
    if (@($resolved | Where-Object { Test-Path -LiteralPath $_ -PathType Container }).Count -gt 0) {
        $scpArgs += '-r'
    }

    $target = "{0}:{1}" -f $global:SV, $RemotePath

    if ($resolved.Count -eq 1) {
        Write-Host ("upload: {0} -> {1} ({2}:{3})" -f $resolved[0], $target, $global:SVIP, $global:SVPORT) -ForegroundColor Green
    }
    else {
        Write-Host ("upload: {0}개 항목 -> {1} ({2}:{3})" -f $resolved.Count, $target, $global:SVIP, $global:SVPORT) -ForegroundColor Green
        $resolved | ForEach-Object { Write-Host ("  {0}" -f $_) -ForegroundColor DarkCyan }
    }

    & scp @scpArgs @resolved $target

    if ($LASTEXITCODE -eq 0) {
        Write-Host "업로드 완료" -ForegroundColor Green
    }
    else {
        Write-Error ("업로드 실패 (exit code: {0})" -f $LASTEXITCODE)
    }
}

function dn # scp remote ($SV) -> $HOME/Downloads, 와일드카드('*.log')·쉼표로 여러 개(a,b,c) 지원
{
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string[]]$RemotePath
    )

    if (-not (Test-ScpReady)) { return }

    # $SVDIR이 설정돼 있으면 상대 경로는 그 디렉터리 기준으로 해석한다. 여러 개는 쉼표로 나열한다 (dn a,b,c).
    $paths = @($RemotePath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { Resolve-SvRemotePath -Path $_ })

    if ($paths.Count -eq 0) {
        Write-Error "받을 원격 경로를 지정해 주세요."
        return
    }

    $downloadDir = Join-Path $HOME 'Downloads'
    $sources = @($paths | ForEach-Object { "{0}:{1}" -f $global:SV, $_ })

    # 원격 경로 중 디렉터리가 하나라도 있으면 -r을 붙인다.
    # 와일드카드(*.tar 등)는 원격 확장을 scp가 하므로 디렉터리 검사를 건너뛴다.
    # 자동완성으로 고른 디렉터리는 ls -p 덕분에 끝에 / 가 붙어 있어 ssh 확인 없이 판별되고,
    # / 없이 직접 입력한 경로만 원격에서 test -d 로 확인한다 (여러 개여도 ssh는 한 번).
    $isDir = $false
    $tests = @()

    foreach ($path in $paths) {
        if ($path.IndexOfAny([char[]]@('*', '?')) -ge 0) { continue }

        if ($path.EndsWith('/')) { $isDir = $true; continue }

        if ($path -eq '~') {
            $tests += 'test -d "$HOME"'
        }
        elseif ($path.StartsWith('~/')) {
            $tests += 'test -d "$HOME/' + $path.Substring(2) + '"'
        }
        else {
            $tests += 'test -d "' + $path + '"'
        }
    }

    if (-not $isDir -and $tests.Count -gt 0) {
        $remoteTest = $tests -join ' || '

        & ssh -o BatchMode=yes -o ConnectTimeout=3 -o RemoteCommand=none -o RequestTTY=no -p $global:SVPORT $global:SV $remoteTest 2>$null
        $isDir = ($LASTEXITCODE -eq 0)
    }

    $scpArgs = @('-P', $global:SVPORT)

    if ($isDir) {
        $scpArgs += '-r'
        Write-Host "원격 디렉터리로 감지되어 -r 옵션으로 다운로드합니다." -ForegroundColor DarkCyan
    }

    if ($sources.Count -eq 1) {
        Write-Host ("download: {0} -> {1} ({2}:{3})" -f $sources[0], $downloadDir, $global:SVIP, $global:SVPORT) -ForegroundColor Green
    }
    else {
        Write-Host ("download: {0}개 항목 -> {1} ({2}:{3})" -f $sources.Count, $downloadDir, $global:SVIP, $global:SVPORT) -ForegroundColor Green
        $sources | ForEach-Object { Write-Host ("  {0}" -f $_) -ForegroundColor DarkCyan }
    }

    & scp @scpArgs @sources $downloadDir

    if ($LASTEXITCODE -eq 0) {
        Write-Host "다운로드 완료" -ForegroundColor Green
    }
    else {
        Write-Error ("다운로드 실패 (exit code: {0})" -f $LASTEXITCODE)
    }
}

function Invoke-FileHash {
    # fnc-ignore
    # md5 / sha256 공용 본체. 명령 이름이 곧 알고리즘 이름이고, 원격에서는 <이름>sum(md5sum, sha256sum)을 쓴다.
    param(
        [ValidateSet('md5', 'sha256')]
        [string]$Algorithm = 'md5',

        [string[]]$Path,
        [string]$RemotePath = '',
        [switch]$Remote,
        [switch]$Help
    )

    if ($Help -or -not $Path -or ($Path.Count -eq 1 -and $Path[0] -match '^(--?help|/\?|/h)$')) {
        $other = if ($Algorithm -eq 'md5') { 'sha256' } else { 'md5' }

        Write-Host ("사용법: {0} <파일>[,<파일>...]                    로컬 파일 해시 (와일드카드 *.rpm 가능)" -f $Algorithm) -ForegroundColor Yellow
        Write-Host ("        {0} <파일>[,<파일>...] -r [원격 디렉터리]   SV에 있는 같은 이름의 파일과 비교" -f $Algorithm) -ForegroundColor Yellow
        Write-Host "  원격 디렉터리를 생략하면 up이 올리는 곳(SVDIR, 없으면 원격 홈)에서 찾는다." -ForegroundColor DarkCyan
        Write-Host ("  예: {0} build.tar.gz   /   up build.tar.gz 다음에 {0} build.tar.gz -r   /   {0} *.rpm -r /opt/pkg" -f $Algorithm) -ForegroundColor DarkCyan
        Write-Host ("  다른 알고리즘은 {0} (쓰는 법은 같다)." -f $other) -ForegroundColor DarkCyan
        return
    }

    $files = Resolve-LocalPathList -Path $Path
    if ($null -eq $files) { return }

    $files = @($files | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })

    if ($files.Count -eq 0) {
        Write-Error "해시를 구할 파일이 없습니다. (디렉터리는 대상이 아닙니다)"
        return
    }

    # 원격 디렉터리를 적으면 -r을 생략해도 비교한다.
    $compare = $Remote -or $PSBoundParameters.ContainsKey('RemotePath')
    if ($compare -and -not (Test-ScpReady)) { return }

    # 리눅스의 md5sum 출력과 눈으로 맞춰 보기 쉽게 소문자로 적는다.
    $local = [ordered]@{}
    foreach ($file in $files) {
        $local[$file] = (Get-FileHash -LiteralPath $file -Algorithm $Algorithm.ToUpper()).Hash.ToLower()
    }

    if (-not $compare) {
        foreach ($file in $files) { "{0}  {1}" -f $local[$file], (Split-Path -Leaf $file) }
        return
    }

    # 원격에서는 같은 이름의 파일을 찾는다. 기준 디렉터리는 up과 같다 (SVDIR, 없으면 원격 홈).
    $dir = Resolve-SvRemotePath -Path $RemotePath
    if (-not $dir.EndsWith('/')) { $dir += '/' }

    # 원격 셸이 공백 경로를 쪼개지 않게 따옴표로 감싼다. ~는 따옴표 안에서 펼쳐지지 않아 $HOME으로 바꾼다. (rt와 같은 규칙)
    $quoted = foreach ($file in $files) {
        $full = $dir + (Split-Path -Leaf $file)
        if ($full.StartsWith('~/')) { '"$HOME' + $full.Substring(1) + '"' } else { '"' + $full + '"' }
    }

    $response = Invoke-SvSsh -Command ("{0}sum -- {1}" -f $Algorithm, (@($quoted) -join ' ')) -IncludeError

    # 출력은 '<해시>  <경로>' 꼴이다. 없는 파일은 오류 줄로 오므로 해시 줄만 골라 이름으로 찾는다.
    # (변수 이름은 대소문자를 가리지 않는다 - $remote로 지으면 -Remote 스위치와 같은 변수가 된다)
    $remoteHash = @{}
    foreach ($line in @($response.Lines)) {
        if ([string]$line -match '^\\?([0-9a-fA-F]{32,64})\s+\*?(.+)$') {
            $remoteHash[($Matches[2].Trim() -replace '^.*/', '')] = $Matches[1].ToLower()
        }
    }

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    Write-Host ("{0}{1}:$esc[0m {2}{3}:{4}$esc[0m  {0}({5}:{6})$esc[0m" -f $sub, $Algorithm, $head, $global:SV, $dir, $global:SVIP, $global:SVPORT)

    if ($remoteHash.Count -eq 0 -and $response.ExitCode -ne 1) {
        Write-Error ("원격 해시를 구하지 못했습니다 (exit code: {0}) {1}" -f $response.ExitCode, (@($response.Lines) -join ' '))
        return
    }

    $same = 0
    $diff = 0
    $gone = 0

    foreach ($file in $files) {
        $name = Split-Path -Leaf $file

        if (-not $remoteHash.ContainsKey($name)) {
            $gone++
            Write-Host ("  없음    {0}   {1}(원격에 파일이 없습니다)$esc[0m" -f $name, $sub) -ForegroundColor Yellow
        }
        elseif ($remoteHash[$name] -eq $local[$file]) {
            $same++
            Write-Host ("  일치    {0}{1}$esc[0m  {2}" -f $sub, $local[$file], $name) -ForegroundColor Green
        }
        else {
            $diff++
            Write-Host ("  불일치  {0}" -f $name) -ForegroundColor Red
            Write-Host ("          {0}로컬 {1}$esc[0m" -f $sub, $local[$file])
            Write-Host ("          {0}원격 {1}$esc[0m" -f $sub, $remoteHash[$name])
        }
    }

    if ($files.Count -gt 1) {
        $color = if ($diff -or $gone) { 'Yellow' } else { 'Green' }
        Write-Host ("결과: 일치 {0} / 불일치 {1} / 원격에 없음 {2}" -f $same, $diff, $gone) -ForegroundColor $color
    }
}

function md5 {
    # 로컬 파일의 MD5를 구한다. -r이면 SV에 있는 같은 이름의 파일과 비교한다. (쉼표·와일드카드로 여러 개, SHA256은 sha256, -h 사용법)
    param(
        [Parameter(Position = 0)]
        [string[]]$Path,

        [Parameter(Position = 1)]
        [string]$RemotePath,

        [Alias('r')][switch]$Remote,
        [Alias('h')][switch]$Help
    )

    Invoke-FileHash -Algorithm md5 @PSBoundParameters
}

function sha256 {
    # 로컬 파일의 SHA256을 구한다. -r이면 SV에 있는 같은 이름의 파일과 비교한다. (쉼표·와일드카드로 여러 개, MD5는 md5, -h 사용법)
    param(
        [Parameter(Position = 0)]
        [string[]]$Path,

        [Parameter(Position = 1)]
        [string]$RemotePath,

        [Alias('r')][switch]$Remote,
        [Alias('h')][switch]$Help
    )

    Invoke-FileHash -Algorithm sha256 @PSBoundParameters
}

function rr # scp -3 remote ($SV) -> remote ($DST), 로컬 경유 전송 (대상 선택: sd)
{
    param(
        [Parameter(Position = 0)]
        [string]$SourcePath,

        [Parameter(Position = 1)]
        [string]$DestPath = '~/'
    )

    # 인자 없이 실행하면 사용법만 보여준다 (Mandatory 입력 프롬프트를 띄우지 않는다).
    if ([string]::IsNullOrWhiteSpace($SourcePath)) {
        Write-Host "사용법: rr <SV 원본경로> [DST 대상경로(기본 ~/)]" -ForegroundColor Yellow
        Write-Host "  1) ss                  : 원본 서버(SV) 선택" -ForegroundColor DarkCyan
        Write-Host "  2) sd                  : 대상 서버(DST) 선택" -ForegroundColor DarkCyan
        Write-Host "  3) rr ~/a.txt ~/dir/   : Tab 자동완성 - 1번째 인자는 SV, 2번째 인자는 DST 경로" -ForegroundColor DarkCyan
        return
    }

    if (-not (Test-ScpReady -RequireDst)) { return }

    # 원본은 SV 기준이므로 $SVDIR을 적용한다 (대상은 DST 소속이라 적용하지 않는다).
    $SourcePath = Resolve-SvRemotePath -Path $SourcePath

    # 와일드카드(*.tar 등)면 원격 확장은 scp가 수행하므로 디렉터리 검사를 건너뛴다 (여러 파일 전송).
    $hasWildcard = $SourcePath.IndexOfAny([char[]]@('*', '?')) -ge 0

    # 원본이 디렉터리일 때만 -r을 붙인다 (dn과 동일: 끝 / 또는 SV에서 test -d 확인).
    $isDir = -not $hasWildcard -and $SourcePath.EndsWith('/')

    if (-not $isDir -and -not $hasWildcard) {
        if ($SourcePath -eq '~') {
            $remoteTest = 'test -d "$HOME"'
        }
        elseif ($SourcePath.StartsWith('~/')) {
            $remoteTest = 'test -d "$HOME/' + $SourcePath.Substring(2) + '"'
        }
        else {
            $remoteTest = 'test -d "' + $SourcePath + '"'
        }

        & ssh -o BatchMode=yes -o ConnectTimeout=3 -o RemoteCommand=none -o RequestTTY=no -p $global:SVPORT $global:SV $remoteTest 2>$null
        $isDir = ($LASTEXITCODE -eq 0)
    }

    # -3: 내 PC가 양쪽에 접속해 중계한다 (서버끼리 직접 신뢰 관계 불필요, scp 진행률 표시 없음).
    # 포트는 양쪽이 다를 수 있어 -P를 쓰지 않는다 — SV/DST 모두 ssh config 별칭이라 config가 공급한다.
    $scpArgs = @('-3')

    if ($isDir) {
        $scpArgs += '-r'
        Write-Host "원격 디렉터리로 감지되어 -r 옵션으로 전송합니다." -ForegroundColor DarkCyan
    }

    $source = "{0}:{1}" -f $global:SV, $SourcePath
    $target = "{0}:{1}" -f $global:DST, $DestPath

    Write-Host ("transfer: {0} -> {1} ({2} -> {3}, 로컬 경유)" -f $source, $target, $global:SVIP, $global:DSTIP) -ForegroundColor Green
    & scp @scpArgs $source $target

    if ($LASTEXITCODE -eq 0) {
        Write-Host "전송 완료" -ForegroundColor Green
    }
    else {
        Write-Error ("전송 실패 (exit code: {0})" -f $LASTEXITCODE)
    }
}

function Get-TextDisplayWidth {
    # fnc-ignore
    # 한글 등 전각 문자는 터미널에서 두 칸을 차지하므로 글자 수 대신 이 폭으로 자리를 맞춘다.
    param([string]$Text)

    $width = 0
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if (($code -ge 0x1100 -and $code -le 0x115F) -or
            ($code -ge 0x2E80 -and $code -le 0xA4CF) -or
            ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
            ($code -ge 0xF900 -and $code -le 0xFAFF) -or
            ($code -ge 0xFE30 -and $code -le 0xFE6F) -or
            ($code -ge 0xFF00 -and $code -le 0xFF60) -or
            ($code -ge 0xFFE0 -and $code -le 0xFFE6)) {
            $width += 2
        }
        else {
            $width += 1
        }
    }

    $width
}

function Get-RemoteEntryStyle {
    # fnc-ignore
    # 파일 종류에 맞는 아이콘과 색을 고른다. 색은 lsd와 같은 구성 - 디렉터리 파랑, 실행 초록, 링크 청록, 그 밖은 기본색.
    param(
        [string]$Name,
        [string]$Type = 'file'
    )

    $esc = [char]27
    $blue = "$esc[38;2;0;135;255m"     # 디렉터리
    $green = "$esc[38;2;0;215;0m"      # 실행 파일
    $cyan = "$esc[38;2;0;215;215m"     # 심볼릭 링크
    $plain = ''                        # 일반 파일은 터미널 기본색

    switch ($Type) {
        'dir'    { return @{ Icon = [char]::ConvertFromUtf32(0xF024B); Color = $blue } }
        'link'   { return @{ Icon = [char]::ConvertFromUtf32(0xF0337); Color = $cyan } }
        'fifo'   { return @{ Icon = [char]::ConvertFromUtf32(0xF0337); Color = $plain } }
        'socket' { return @{ Icon = [char]::ConvertFromUtf32(0xF0337); Color = $plain } }
    }

    $color = if ($Type -eq 'exec') { $green } else { $plain }
    $ext = [IO.Path]::GetExtension($Name).TrimStart('.').ToLower()

    # 아이콘만 확장자로 구분한다 (색은 종류로만).
    $icon = switch ($ext) {
        { $_ -in 'zip', 'gz', 'tgz', 'tar', 'bz2', 'xz', 'zst', '7z', 'rar', 'jar', 'war', 'rpm', 'deb' } { [char]::ConvertFromUtf32(0xF410); break }
        { $_ -in 'png', 'jpg', 'jpeg', 'gif', 'bmp', 'svg', 'ico', 'webp', 'mp4', 'avi', 'mkv' }          { [char]::ConvertFromUtf32(0xF1C5); break }
        { $_ -in 'c', 'h', 'cpp', 'hpp', 'cc', 'cs', 'py', 'js', 'ts', 'go', 'rs', 'java', 'rb', 'php', 'pl', 'lua', 'sql', 'ps1', 'psm1' } { [char]::ConvertFromUtf32(0xF1C9); break }
        { $_ -in 'sh', 'bash', 'zsh', 'ksh', 'run' }                                                      { [char]::ConvertFromUtf32(0xF489); break }
        { $_ -in 'conf', 'cfg', 'ini', 'yaml', 'yml', 'json', 'xml', 'toml', 'properties', 'env', 'service' } { [char]::ConvertFromUtf32(0xF0493); break }
        'pdf'                                                                                             { [char]::ConvertFromUtf32(0xF1C1); break }
        { $_ -in 'log', 'out', 'err', 'md', 'txt', 'rst', 'csv', 'doc', 'docx', 'xls', 'xlsx' }           { [char]::ConvertFromUtf32(0xF0219); break }
        default                                                                                           { $null }
    }

    if (-not $icon) {
        $icon = if ($Type -eq 'exec') { [char]::ConvertFromUtf32(0xF489) } else { [char]::ConvertFromUtf32(0xF0214) }
    }

    return @{ Icon = $icon; Color = $color }
}

function Write-RemoteListing {
    # fnc-ignore
    # 원격에서 받아온 이름 목록(ls -1 -F)에 아이콘·색을 입혀 여러 열로 그린다. (rl 전용 - 서버에는 아무것도 설치하지 않는다)
    param(
        [string[]]$Names,
        [int]$Width = 0
    )

    $esc = [char]27

    $entries = @(foreach ($raw in $Names) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }

        $name = $raw.TrimEnd()
        $type = 'file'

        switch -CaseSensitive ($name.Substring($name.Length - 1)) {
            '/' { $type = 'dir' }
            '*' { $type = 'exec' }
            '@' { $type = 'link' }
            '|' { $type = 'fifo' }
            '=' { $type = 'socket' }
        }

        # ls -F가 붙인 종류 표시는 이름에서 떼어낸다.
        if ($type -ne 'file') { $name = $name.Substring(0, $name.Length - 1) }

        $style = Get-RemoteEntryStyle -Name $name -Type $type
        [pscustomobject]@{
            Name  = $name
            Icon  = $style.Icon
            Color = $style.Color
            Width = (Get-TextDisplayWidth $name) + 2   # 아이콘 + 사이 공백
        }
    })

    if ($entries.Count -eq 0) { return }

    if ($Width -le 0) { $Width = try { [Console]::WindowWidth } catch { 80 } }

    $cell = ($entries | Measure-Object Width -Maximum).Maximum + 2
    $cols = [Math]::Max(1, [Math]::Floor($Width / $cell))
    $rows = [Math]::Ceiling($entries.Count / $cols)

    for ($r = 0; $r -lt $rows; $r++) {
        $line = ''

        for ($c = 0; $c -lt $cols; $c++) {
            # ls -C처럼 세로로 먼저 채운다.
            $i = $c * $rows + $r
            if ($i -ge $entries.Count) { continue }

            $e = $entries[$i]
            $reset = if ($e.Color) { "$esc[0m" } else { '' }
            $line += "{0}{1} {2}{3}" -f $e.Color, $e.Icon, $e.Name, $reset
            if ($c -lt $cols - 1) { $line += ' ' * [Math]::Max(1, $cell - $e.Width) }
        }

        [Console]::Write($line.TrimEnd() + "`n")
    }
}

function Format-RemoteSize {
    # fnc-ignore
    # 바이트를 lsd처럼 "0 B / 28 B / 4.0 KB / 158 MB / 1.5 GB"로 쓰고 크기대에 맞는 색을 고른다. (rl -l 전용)
    param([long]$Bytes)

    $esc = [char]27
    $grey = "$esc[38;5;245m"     # 0 바이트
    $small = "$esc[38;5;229m"    # ~1MB
    $medium = "$esc[38;5;216m"   # ~1GB
    $large = "$esc[38;5;172m"    # 1GB 이상

    if ($Bytes -le 0) { return @{ Text = '0 B'; Color = $grey } }

    $units = @('B', 'KB', 'MB', 'GB', 'TB')
    $value = [double]$Bytes
    $unit = 0

    while ($value -ge 1024 -and $unit -lt ($units.Count - 1)) {
        $value = $value / 1024
        $unit++
    }

    # 10 미만이면 소수 한 자리까지 (lsd와 같은 표기)
    $text = if ($unit -eq 0) { "{0:0} {1}" -f $value, $units[$unit] }
        elseif ($value -lt 10) { "{0:0.0} {1}" -f $value, $units[$unit] }
        else { "{0:0} {1}" -f $value, $units[$unit] }

    $color = if ($Bytes -lt 1MB) { $small } elseif ($Bytes -lt 1GB) { $medium } else { $large }

    @{ Text = $text; Color = $color }
}

function Format-RemotePermission {
    # fnc-ignore
    # 권한 문자열에 lsd와 같은 색을 입힌다 - 종류 문자는 파랑, r 진초록, w 노랑, x 빨강, 없음은 회색. (rl -l 전용)
    param([string]$Permission)

    $esc = [char]27
    $blue = "$esc[34m"
    $read = "$esc[38;5;28m"
    $write = "$esc[33m"
    $exec = "$esc[31m"
    $none = "$esc[38;5;245m"
    $reset = "$esc[0m"

    $out = ''

    for ($i = 0; $i -lt $Permission.Length; $i++) {
        $ch = $Permission[$i]

        # 첫 글자는 파일 종류. lsd처럼 일반 파일은 점으로 보여준다.
        if ($i -eq 0) {
            $shown = if ($ch -eq '-') { '.' } else { $ch }
            $out += "$blue$shown$reset"
            continue
        }

        $color = switch ($ch) {
            'r' { $read; break }
            'w' { $write; break }
            'x' { $exec; break }
            's' { $exec; break }
            'S' { $exec; break }
            't' { $exec; break }
            'T' { $exec; break }
            default { $none }
        }

        $out += "$color$ch$reset"
    }

    $out
}

function Format-RemoteDate {
    # fnc-ignore
    # 수정 시각을 "2026-09-21 월 17:18:47"로 쓰고 lsd처럼 최근일수록 밝은 초록으로 표시한다. (rl -l 전용)
    param([datetime]$Date)

    $esc = [char]27
    $age = (Get-Date) - $Date

    $color = if ($age.TotalHours -lt 1) { "$esc[38;5;40m" }
        elseif ($age.TotalDays -lt 1) { "$esc[38;5;42m" }
        else { "$esc[38;5;36m" }

    $day = '일월화수목금토'[[int]$Date.DayOfWeek]

    @{ Text = ("{0:yyyy-MM-dd} {1} {0:HH:mm:ss}" -f $Date, $day); Color = $color }
}

function Write-RemoteLongListing {
    # fnc-ignore
    # 원격 ls -l 결과를 lsd -al과 같은 색 구성으로 다시 그린다. (rl -l 전용, 형식이 다르면 받은 줄을 그대로 출력)
    param([string[]]$Lines)

    $esc = [char]27
    $reset = "$esc[0m"
    $dim = "$esc[38;5;245m"

    # ls -l 한 줄: 권한 링크수 소유자 그룹 크기 날짜_시각 이름
    $pattern = '^(?<perm>[bcdlps-][rwxsStT-]{9}[.+@]?)\s+(?<links>\d+)\s+(?<user>\S+)\s+(?<group>\S+)\s+(?<size>\d+)\s+(?<date>\d{4}-\d{2}-\d{2})_(?<time>\d{2}:\d{2}:\d{2})\s+(?<name>.*)$'

    $rows = @()
    $raw = @()

    foreach ($line in $Lines) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match '^total\s') { continue }          # lsd는 합계 줄을 쓰지 않는다

        $m = [regex]::Match($line, $pattern)
        if (-not $m.Success) {
            $raw += $line
            continue
        }

        $perm = $m.Groups['perm'].Value
        $name = $m.Groups['name'].Value
        $target = ''

        # 심볼릭 링크는 "이름 -> 대상" 형태로 온다.
        if ($perm[0] -eq 'l' -and $name -match '^(?<n>.*?) -> (?<t>.*)$') {
            $target = $Matches['t']
            $name = $Matches['n']
        }

        $type = switch ($perm[0]) {
            'd' { 'dir'; break }
            'l' { 'link'; break }
            'p' { 'fifo'; break }
            's' { 'socket'; break }
            default { if ($perm -match '^.{1,3}x') { 'exec' } else { 'file' } }
        }

        $style = Get-RemoteEntryStyle -Name $name -Type $type
        $size = Format-RemoteSize -Bytes ([long]$m.Groups['size'].Value)
        $stamp = [datetime]::ParseExact(("{0} {1}" -f $m.Groups['date'].Value, $m.Groups['time'].Value), 'yyyy-MM-dd HH:mm:ss', $null)
        $date = Format-RemoteDate -Date $stamp

        $rows += [pscustomobject]@{
            Perm   = $perm
            Size   = $size
            Date   = $date
            Icon   = $style.Icon
            Color  = $style.Color
            Name   = $name
            Target = $target
        }
    }

    foreach ($line in $raw) { Write-Host $line }
    if ($rows.Count -eq 0) { return }

    $sizeWidth = ($rows | ForEach-Object { $_.Size.Text.Length } | Measure-Object -Maximum).Maximum

    foreach ($row in $rows) {
        $nameText = if ($row.Color) { "{0}{1} {2}$reset" -f $row.Color, $row.Icon, $row.Name } else { "{0} {1}" -f $row.Icon, $row.Name }
        if ($row.Target) { $nameText += " $dim-> $($row.Target)$reset" }

        [Console]::Write(("{0}  {1}{2}$reset  {3}{4}$reset  {5}`n" -f
            (Format-RemotePermission -Permission $row.Perm),
            $row.Size.Color,
            $row.Size.Text.PadLeft($sizeWidth),
            $row.Date.Color,
            $row.Date.Text,
            $nameText))
    }
}

function rl # ls remote ($SV), 경로 생략 시 $SVDIR 목록. 기본은 색상 짧은 목록, -l이면 상세 목록 (-a는 항상 포함)
{
    # param으로 받으면 -t, -r 같은 ls 옵션이 PowerShell 매개변수로 해석되므로 $args를 직접 나눈다.
    $options = @()
    $paths = @()

    foreach ($arg in $args) {
        $text = [string]$arg
        if ($text.StartsWith('-')) { $options += $text } else { $paths += $text }
    }

    if (-not (Test-ScpReady)) { return }

    # 경로를 생략하면 $SVDIR(미설정이면 원격 홈)을 보여준다. 상대 경로 해석은 up/dn과 같다.
    if ($paths.Count -eq 0) { $paths = @('') }

    $shown = @()
    $quoted = @()

    foreach ($path in $paths) {
        $resolved = Resolve-SvRemotePath -Path $path
        $shown += $resolved

        # 원격 셸이 공백 경로를 쪼개지 않게 따옴표로 감싼다. ~는 따옴표 안에서 펼쳐지지 않아 $HOME으로 바꾸고,
        # 마지막 이름에 와일드카드(*.log 등)가 있으면 그 부분만 따옴표 밖에 두어 원격 셸이 펼치게 한다.
        $dirPart = $resolved
        $namePart = ''
        $slash = $resolved.LastIndexOf('/')
        $leaf = $resolved.Substring($slash + 1)

        if ($leaf.IndexOfAny([char[]]@('*', '?')) -ge 0) {
            $dirPart = $resolved.Substring(0, $slash + 1)
            $namePart = $leaf
        }

        if ($dirPart -eq '~' -or $dirPart.StartsWith('~/')) {
            $dirPart = '$HOME' + $dirPart.Substring(1)
        }

        $quoted += if ($dirPart) { '"' + $dirPart + '"' + $namePart } else { $namePart }
    }

    # 다른 명령으로 넘길 때(rl | sls log)는 색상 코드가 섞이지 않게 끈다.
    $piped = $MyInvocation.PipelinePosition -lt $MyInvocation.PipelineLength
    $color = if ($piped) { '--color=never' } else { '--color=always' }

    # -a는 항상. -l(-la, --long 등 포함)을 준 경우에만 상세 목록으로 본다 (-h로 읽기 쉬운 크기).
    $isLong = @($options | Where-Object { $_ -cmatch '^-[A-Za-z]*l' -or $_ -eq '--long' }).Count -gt 0

    # 짧은 목록은 서버 색상(LS_COLORS)에 기대지 않고 이름만 받아 이 PC에서 아이콘·색을 입혀 그린다.
    # (갓 설치한 서버에서도 똑같이 보이도록 - 서버에는 아무것도 설치하지 않는다)
    $renderLocal = -not $piped

    $remoteCmd = if ($isLong) {
        # 상세 목록도 색은 이 PC에서 입힌다. 시각은 파싱하기 좋게 고정 형식으로 받는다.
        if ($piped) {
            (@('ls', '-a', '-h', $color) + $options + $quoted) -join ' '
        }
        else {
            # 사용자가 이미 -l 계열을 줬으므로 중복해서 붙이지 않는다. (lsd식 --long은 ls가 모르므로 -l로 바꾼다)
            $lsOptions = @($options | ForEach-Object { if ($_ -eq '--long') { '-l' } else { $_ } })
            (@('ls', '-a') + $lsOptions + @('--color=never', '--time-style=+%Y-%m-%d_%H:%M:%S') + $quoted) -join ' '
        }
    }
    elseif ($piped) {
        (@('ls', '-a', '--color=never') + $options + @('-1') + $quoted) -join ' '
    }
    else {
        # 우리 옵션을 뒤에 두어 사용자가 준 -C/-1/--color 보다 우선하게 한다.
        (@('ls', '-a') + $options + @('-1', '-F', '--color=never') + $quoted) -join ' '
    }

    # 어느 서버의 어느 경로인지가 한눈에 들어오도록 서버:경로는 굵은 코랄, 접속 정보는 흐리게 쓴다.
    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"
    Write-Host ("{0}list:$esc[0m {1}{2}:{3}$esc[0m  {0}({4}:{5})$esc[0m" -f $sub, $head, $global:SV, ($shown -join ' '), $global:SVIP, $global:SVPORT)

    # config의 Host * RemoteCommand와 충돌하지 않게 무효화하고, 한글 파일명이 깨지지 않게 조회 중에만 UTF-8로 받는다.
    $prevEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

        if ($renderLocal) {
            $received = @(& ssh -o BatchMode=yes -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no -p $global:SVPORT $global:SV $remoteCmd)
            $exit = $LASTEXITCODE
            $group = [System.Collections.Generic.List[string]]::new()

            foreach ($line in $received) {
                # 경로를 여러 개 주면 ls가 "경로:" 머리글과 빈 줄로 묶어서 내보낸다.
                if ([string]::IsNullOrWhiteSpace($line)) { continue }

                if ($paths.Count -gt 1 -and $line.EndsWith(':')) {
                    if ($group.Count -gt 0) {
                        if ($isLong) { Write-RemoteLongListing -Lines $group } else { Write-RemoteListing -Names $group }
                        $group.Clear()
                    }

                    Write-Host $line -ForegroundColor DarkCyan
                    continue
                }

                $group.Add($line)
            }

            if ($group.Count -gt 0) {
                if ($isLong) { Write-RemoteLongListing -Lines $group } else { Write-RemoteListing -Names $group }
            }

            $global:LASTEXITCODE = $exit
        }
        else {
            & ssh -o BatchMode=yes -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no -p $global:SVPORT $global:SV $remoteCmd
        }
    }
    finally {
        [Console]::OutputEncoding = $prevEncoding
    }

    if ($LASTEXITCODE -ne 0) {
        Write-Error ("원격 목록 조회 실패 (exit code: {0})" -f $LASTEXITCODE)
    }
}

function Format-RemoteUptime {
    # fnc-ignore
    # /proc/uptime의 초를 "12일 03시간 / 3시간 07분 / 12분"으로 쓴다. (rs 표시용)
    param([double]$Seconds)

    $total = [int][Math]::Round($Seconds)
    $days = [int]($total / 86400)
    $hours = [int](($total % 86400) / 3600)
    $mins = [int](($total % 3600) / 60)

    if ($days -gt 0) { return ("{0}일 {1:d2}시간" -f $days, $hours) }
    if ($hours -gt 0) { return ("{0}시간 {1:d2}분" -f $hours, $mins) }
    return ("{0}분" -f $mins)
}

function New-RatioBar {
    # fnc-ignore
    # 0~1 비율을 막대로 만들고 70% / 90%를 넘으면 색을 올린다. (rs 표시용)
    param(
        [double]$Ratio,
        [int]$Width = 14
    )

    if ($Ratio -lt 0) { $Ratio = 0 }
    if ($Ratio -gt 1) { $Ratio = 1 }

    $esc = [char]27
    $filled = [int][Math]::Round($Width * $Ratio)
    $color = if ($Ratio -ge 0.9) { "$esc[38;5;203m" } elseif ($Ratio -ge 0.7) { "$esc[38;5;179m" } else { "$esc[38;5;108m" }

    "{0}{1}$esc[38;5;238m{2}$esc[0m" -f $color, (([string][char]0x2588) * $filled), (([string][char]0x2591) * ($Width - $filled))
}

function Format-RemoteLogLine {
    # fnc-ignore
    # 로그 한 줄에 심각도에 따라 색을 입혀 돌려준다. (rt 전용 - 서버 설정과 무관하게 이 PC에서 입힌다)
    # 대량 출력에서는 줄마다 정규식을 새로 만드는 비용이 커지므로 처음 한 번만 만들어 재사용한다.
    param([string]$Line)

    if (-not $script:rt_log_style) {
        $esc = [char]27
        $script:rt_log_style = @{
            Red    = "$esc[38;2;255;89;94m"
            Yellow = "$esc[38;2;255;202;58m"
            Cyan   = "$esc[38;5;80m"
            Dim    = "$esc[38;5;245m"
            Reset  = "$esc[0m"
            Head   = [regex]::new('^==>.*<==$')
            # 줄 맨 앞(시각 뒤여도 된다)에 오는 수준 표시. Info/Debug로 시작하는 형식이 여기서 잡힌다.
            Level  = [regex]::new('^[\s\[\(<]*(trace|debug|verbose|fine|information|info|notice|warning|warn|error|err|fatal|critical|crit|severe|alert|emerg|panic)(?![A-Za-z])[\]\)>]*\s*[:\-|]*\s*', 'IgnoreCase')
            Error  = [regex]::new('(?i)(\b(fatal|critical|crit|alert|emerg|errors?|err|fail|failed|failures?|denied|refused)\b|no such file|cannot open|permission denied)')
            Warn   = [regex]::new('(?i)\b(warn|warning)\b')
            Stamp  = [regex]::new('^(\S{3}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}|\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}[^\s]*|\[[^\]]+\])')
        }
    }

    $style = $script:rt_log_style

    # tail이 파일을 바꿔 읽을 때 넣는 머리글
    if ($style.Head.IsMatch($Line)) { return ("{0}{1}{2}" -f $style.Cyan, $Line, $style.Reset) }

    # 수준 표시를 먼저 본다. 줄 맨 앞에 없으면(시각이 앞선 형식이면) 시각을 떼고 다시 본다.
    # 수준이 있으면 그 수준을 따른다 (본문에 error 같은 낱말이 섞였다고 Info 줄이 빨개지지 않게).
    # [DEBUG]처럼 대괄호로 감싼 수준도 있어 시각 규칙보다 먼저 확인한다.
    $stamp = $style.Stamp.Match($Line)
    $head = ''
    $rest = $Line
    $level = $style.Level.Match($Line)

    if (-not $level.Success -and $stamp.Success) {
        $head = $stamp.Value
        $rest = $Line.Substring($stamp.Length)
        $level = $style.Level.Match($rest)
    }

    if ($level.Success) {
        switch -Regex ($level.Groups[1].Value.ToLowerInvariant()) {
            '^(fatal|critical|crit|severe|alert|emerg|panic|error|err)$' { return ("{0}{1}{2}" -f $style.Red, $Line, $style.Reset) }
            '^(warning|warn)$' { return ("{0}{1}{2}" -f $style.Yellow, $Line, $style.Reset) }
            '^(debug|trace|verbose|fine)$' { return ("{0}{1}{2}" -f $style.Dim, $Line, $style.Reset) }
            default {
                # info/notice는 흔하고 대개 정상 동작이라 시각·수준만 흐리게 하고 본문은 그대로 둔다.
                return ("{0}{1}{2}{3}{4}" -f $style.Dim, $head, $level.Value, $style.Reset, $rest.Substring($level.Length))
            }
        }
    }

    if ($style.Error.IsMatch($Line)) { return ("{0}{1}{2}" -f $style.Red, $Line, $style.Reset) }
    if ($style.Warn.IsMatch($Line)) { return ("{0}{1}{2}" -f $style.Yellow, $Line, $style.Reset) }

    # 수준 표시가 없는 줄은 맨 앞 시각만 흐리게 해서 본문이 눈에 들어오게 한다.
    if ($stamp.Success) { return ("{0}{1}{2}{3}" -f $style.Dim, $stamp.Value, $style.Reset, $Line.Substring($stamp.Length)) }

    $Line
}

function Get-RemoteStatusCommand {
    # fnc-ignore
    # rs가 보낼 원격 명령을 한 줄로 만든다. (여러 줄 문자열은 CR이 섞여 원격 셸이 오해할 수 있어 한 줄로 이어 붙인다)
    param([int]$Top = 5)

    # 갓 설치한 서버에서도 되도록 /proc과 coreutils만 쓴다. 한 번의 접속으로 모두 받아 '@@구간' 표시로 나눈다.
    $segments = @(
        'echo @@host',
        'hostname 2>/dev/null',
        'grep -E ^PRETTY_NAME= /etc/os-release 2>/dev/null',
        'uname -srm 2>/dev/null',
        'echo @@uptime',
        'cat /proc/uptime 2>/dev/null',
        'echo @@load',
        'cat /proc/loadavg 2>/dev/null',
        'grep -c ^processor /proc/cpuinfo 2>/dev/null',
        'echo @@mem',
        'grep -E "^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):" /proc/meminfo 2>/dev/null',
        'echo @@disk',
        'df -P -k 2>/dev/null',
        'echo @@proc',
        ('ps -eo pcpu=,pmem=,rss=,comm= 2>/dev/null | sort -k1 -rn | head -{0}' -f [Math]::Max(1, $Top)),
        'echo @@who',
        'who 2>/dev/null | head -5',
        'echo @@end'
    )

    $segments -join '; '
}

function Get-RemoteStatusLines {
    # fnc-ignore
    # rs 본문(호스트~접속자)을 색이 들어간 줄 목록으로 만든다. (한 번 출력과 -w 갱신이 같은 그림을 쓰도록 렌더는 여기 한 곳)
    param([object]$Response)

    $esc = [char]27
    $dim = "$esc[38;5;245m"
    $label = "$esc[38;5;110m"
    $warn = "$esc[38;2;233;196;106m"
    $reset = "$esc[0m"
    $labelWidth = 12

    $out = [System.Collections.Generic.List[string]]::new()

    function Add-Row {
        # fnc-ignore
        param([string]$Name, [string]$Value)
        $pad = [Math]::Max(1, $labelWidth - (Get-TextDisplayWidth $Name))
        $out.Add(("  {0}{1}{2}{3}{4}" -f $label, $Name, $reset, (' ' * $pad), $Value))
    }

    $bucket = @{}
    $section = ''

    foreach ($raw in @($Response.Lines)) {
        $line = [string]$raw

        if ($line.StartsWith('@@')) {
            $section = $line.Substring(2).Trim()
            if (-not $bucket.ContainsKey($section)) { $bucket[$section] = [System.Collections.Generic.List[string]]::new() }
            continue
        }

        if (-not $section -or [string]::IsNullOrWhiteSpace($line)) { continue }
        $bucket[$section].Add($line.TrimEnd())
    }

    # 구간이 통째로 없으면 $bucket[이름]이 $null이라 @( )로 감싸도 '$null 한 개' 배열이 된다. 여기서 걸러 아래 코드가 터지지 않게 한다.
    # 앞의 쉼표는 한 줄짜리 구간이 배열에서 풀려 문자열이 되는 것을 막는다(그러면 [0]이 첫 글자가 된다).
    function Get-Part { param([string]$Name) , @($bucket[$Name] | Where-Object { $null -ne $_ }) }

    if (-not $bucket.ContainsKey('end')) {
        $out.Add(("  {0}조회가 중간에 끊겼습니다. 아래 내용은 받은 부분까지입니다.{1}" -f $warn, $reset))
    }

    # ── 호스트 / 커널 ──
    $hostLines = Get-Part 'host'
    $hostName = if ($hostLines.Count -gt 0) { $hostLines[0] } else { '' }
    $pretty = ''
    $kernel = ''

    foreach ($line in $hostLines) {
        if ($line -match '^PRETTY_NAME=\s*"?(.+?)"?\s*$') { $pretty = $Matches[1] }
        elseif ($line -ne $hostName) { $kernel = $line }
    }

    if ($hostName -or $pretty -or $kernel) {
        $parts = @($hostName, $pretty, $kernel) | Where-Object { $_ }
        Add-Row '호스트' ($parts -join " $dim·$reset ")
    }

    # ── 가동시간 ──
    $uptimeLines = Get-Part 'uptime'
    $uptimeLine = if ($uptimeLines.Count -gt 0) { $uptimeLines[0] } else { '' }

    if ($uptimeLine -match '^\s*([0-9.]+)') {
        $booted = (Get-Date).AddSeconds( - [double]$Matches[1])
        Add-Row '가동시간' ("{0}  {1}({2:yyyy-MM-dd HH:mm} 부팅){3}" -f (Format-RemoteUptime ([double]$Matches[1])), $dim, $booted, $reset)
    }

    # ── 부하 ──
    $loadLines = Get-Part 'load'

    if ($loadLines.Count -gt 0 -and $loadLines[0] -match '^([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)') {
        $one = [double]$Matches[1]
        $text = "{0} {1} {2}" -f $Matches[1], $Matches[2], $Matches[3]
        $cpu = 0

        if ($loadLines.Count -gt 1) { [void][int]::TryParse($loadLines[1].Trim(), [ref]$cpu) }

        if ($cpu -gt 0) {
            # 1분 부하를 코어 수로 나눠 100%에 얼마나 가까운지로 본다.
            $text = "{0}  {1}(CPU {2}개 · 1분 {3:0}%){4}" -f $text, $dim, $cpu, ($one / $cpu * 100), $reset
        }

        Add-Row '부하' $text
    }

    # ── 메모리 / 스왑 ──
    $meminfo = @{}

    foreach ($line in (Get-Part 'mem')) {
        if ($line -match '^(\w+):\s+(\d+)\s*kB') { $meminfo[$Matches[1]] = [long]$Matches[2] }
    }

    if ($meminfo.ContainsKey('MemTotal') -and $meminfo['MemTotal'] -gt 0) {
        $total = $meminfo['MemTotal']

        # MemAvailable이 없는 옛 커널은 free+buffers+cached로 대신 센다.
        $available = if ($meminfo.ContainsKey('MemAvailable')) { $meminfo['MemAvailable'] }
            else { [long]$meminfo['MemFree'] + [long]$meminfo['Buffers'] + [long]$meminfo['Cached'] }

        $used = $total - $available
        $ratio = $used / $total

        Add-Row '메모리' ("{0} {1,3:0}%  {2}{3} / {4}{5}" -f (New-RatioBar -Ratio $ratio), ($ratio * 100), $dim, (Format-RemoteSize ($used * 1024)).Text, (Format-RemoteSize ($total * 1024)).Text, $reset)
    }

    if ($meminfo.ContainsKey('SwapTotal') -and $meminfo['SwapTotal'] -gt 0) {
        $swapTotal = $meminfo['SwapTotal']
        $swapUsed = $swapTotal - [long]$meminfo['SwapFree']
        $swapRatio = $swapUsed / $swapTotal

        Add-Row '스왑' ("{0} {1,3:0}%  {2}{3} / {4}{5}" -f (New-RatioBar -Ratio $swapRatio), ($swapRatio * 100), $dim, (Format-RemoteSize ($swapUsed * 1024)).Text, (Format-RemoteSize ($swapTotal * 1024)).Text, $reset)
    }

    # ── 디스크 ──
    # tmpfs 같은 가상 파일시스템은 용량 점검에 의미가 없어 제외한다.
    $skip = @('tmpfs', 'devtmpfs', 'none', 'overlay', 'udev', 'squashfs', 'shm', 'efivarfs', 'ramfs', 'cgroup')
    $disks = [System.Collections.Generic.List[object]]::new()

    foreach ($line in (Get-Part 'disk')) {
        if ($line -match '^Filesystem') { continue }

        # df -P는 "장치 1K블록 사용 가용 사용% 마운트" 6열로 줄바꿈 없이 내보낸다.
        $cols = -split $line
        if ($cols.Count -lt 6) { continue }
        if ($skip -contains $cols[0].ToLowerInvariant()) { continue }

        $totalKb = 0L
        $usedKb = 0L

        if (-not [long]::TryParse($cols[1], [ref]$totalKb)) { continue }
        [void][long]::TryParse($cols[2], [ref]$usedKb)
        if ($totalKb -le 0) { continue }

        # 사용률은 df가 적은 값(예약 블록을 뺀 기준)을 그대로 쓴다. df -h와 숫자가 달라 보이지 않게 하려는 것.
        $ratio = if ($cols[4] -match '^([0-9]+)%$') { [double]$Matches[1] / 100 } else { $usedKb / $totalKb }

        $disks.Add([pscustomobject]@{ Mount = $cols[5]; Ratio = $ratio; Used = $usedKb; Total = $totalKb })
    }

    $shownDisks = @($disks | Sort-Object Ratio -Descending | Select-Object -First 5)

    for ($i = 0; $i -lt $shownDisks.Count; $i++) {
        $row = $shownDisks[$i]
        $name = if ($i -eq 0) { '디스크' } else { '' }

        Add-Row $name ("{0} {1,3:0}%  {2,-16} {3}{4} / {5}{6}" -f (New-RatioBar -Ratio $row.Ratio), ($row.Ratio * 100), $row.Mount, $dim, (Format-RemoteSize ($row.Used * 1024)).Text, (Format-RemoteSize ($row.Total * 1024)).Text, $reset)
    }

    # ── 상위 프로세스 ──
    $procLines = Get-Part 'proc'
    $shownProc = 0

    foreach ($line in $procLines) {
        $cols = -split $line.Trim()
        if ($cols.Count -lt 4) { continue }

        $pcpu = 0.0
        $pmem = 0.0
        $rss = 0L
        [void][double]::TryParse($cols[0], [ref]$pcpu)
        [void][double]::TryParse($cols[1], [ref]$pmem)
        [void][long]::TryParse($cols[2], [ref]$rss)

        # comm에 공백이 있을 수 있어 나머지 열을 모두 이름으로 본다.
        $command = ($cols[3..($cols.Count - 1)] -join ' ')
        $name = if ($shownProc -eq 0) { '프로세스' } else { '' }

        Add-Row $name ("{0,5:0.0}% cpu  {1,4:0.0}% mem  {2}{3,-9}{4} {5}" -f $pcpu, $pmem, $dim, (Format-RemoteSize ($rss * 1024)).Text, $reset, $command)
        $shownProc++
    }

    # ── 접속자 ──
    $whoLines = Get-Part 'who'

    if ($whoLines.Count -eq 0) {
        Add-Row '접속자' ("{0}없음{1}" -f $dim, $reset)
    }
    else {
        for ($i = 0; $i -lt $whoLines.Count; $i++) {
            $name = if ($i -eq 0) { '접속자' } else { '' }
            Add-Row $name (($whoLines[$i] -replace '\s+', ' ').Trim())
        }
    }

    if ($bucket.Count -eq 0) {
        $out.Add(("  {0}/proc을 읽지 못했습니다. 리눅스 서버가 아닐 수 있습니다.{1}" -f $warn, $reset))
    }

    $out.ToArray()
}

function rs {
    # 선택된 SV의 상태를 한 화면으로 요약한다. (-n 프로세스 줄 수, -w 초 간격으로 계속 갱신 / 원격에는 설치할 것이 없다)
    param(
        [Alias('n')][int]$Top = 5,
        [Alias('w')][double]$Watch = 0
    )

    if (-not (Test-ScpReady)) { return }

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"
    $warn = "$esc[38;2;233;196;106m"
    $command = Get-RemoteStatusCommand -Top $Top

    # 기본: 한 번 조회해서 그대로 출력한다.
    if ($Watch -le 0) {
        $response = Invoke-SvSsh -Command $command

        if ($response.ExitCode -ne 0) {
            Write-Error ("원격 상태 조회 실패 (exit code: {0})" -f $response.ExitCode)
            return
        }

        Write-Host ("{0}status:$esc[0m {1}{2}$esc[0m  {0}({3}:{4})$esc[0m" -f $sub, $head, $global:SV, $global:SVIP, $global:SVPORT)
        foreach ($line in @(Get-RemoteStatusLines -Response $response)) { Write-Host $line }
        return
    }

    # -w: 대체 화면(페이저와 같은 방식)에서 같은 자리를 다시 그린다.
    # 커서 좌표로 되감지 않는 이유는 줄이 접히면(창이 좁으면) 실제 차지한 줄 수가 달라져 화면이 밀리기 때문이다.
    # 갱신마다 ssh를 새로 맺으므로 간격은 1초 아래로 내리지 않는다.
    $interval = [Math]::Max(1, $Watch)
    $screen = -not [Console]::IsOutputRedirected
    $prevEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

    $round = 0
    $frame = @()

    try {
        if ($screen) { [Console]::Write("$esc[?1049h$esc[?25l") }

        while ($true) {
            $round++
            $response = Invoke-SvSsh -Command $command

            $frame = [System.Collections.Generic.List[string]]::new()
            $frame.Add(("{0}status:$esc[0m {1}{2}$esc[0m  {0}({3}:{4})$esc[0m  {0}· {5:0.#}초 간격 · {6}회 · {7:HH:mm:ss} · Ctrl+C 종료$esc[0m" -f
                    $sub, $head, $global:SV, $global:SVIP, $global:SVPORT, $interval, $round, (Get-Date)))

            if ($response.ExitCode -ne 0) {
                # 재부팅 중일 수 있으니 멈추지 않고 다음 차례에 다시 물어본다.
                $frame.Add(("  {0}조회 실패 (exit code: {1}) - 다음 갱신에 다시 시도합니다.$esc[0m" -f $warn, $response.ExitCode))
            }
            else {
                foreach ($line in @(Get-RemoteStatusLines -Response $response)) { $frame.Add($line) }
            }

            # 인코딩을 바꾸면 Console.Out이 새로 만들어지므로 여기서 잡는다. (rt와 같은 이유)
            $writer = [Console]::Out

            if ($screen) {
                # 맨 위로 옮겨 한 번에 그린다. 줄 끝 ESC[K는 더 길었던 줄의 잔상을, 끝의 ESC[J는 줄어든 아래쪽을 지운다.
                # 마지막 줄에 줄바꿈을 넣지 않아야 화면이 한 줄 밀리지 않는다.
                $writer.Write("$esc[H" + ($frame -join "$esc[K`r`n") + "$esc[K$esc[J")
            }
            else {
                foreach ($line in $frame) { $writer.WriteLine($line) }
                $writer.WriteLine()
            }

            $writer.Flush()
            Start-Sleep -Milliseconds ([int]($interval * 1000))
        }
    }
    finally {
        if ($screen) {
            # 원래 화면으로 돌아간 뒤, 마지막으로 본 내용을 한 번만 남긴다.
            [Console]::Write("$esc[?25h$esc[?1049l")
            foreach ($line in $frame) { Write-Host $line }
        }

        [Console]::OutputEncoding = $prevEncoding
    }
}
# rt로 본 로그 경로를 기억해 두는 파일. 한 줄에 'SV<TAB>경로<TAB>시각'을 덧붙이기만 한다
# (여러 pane이 동시에 기록해도 서로 덮어쓰지 않는다). 이 PC에만 남고 저장소에는 올라가지 않는다.
# 위치는 프로필 폴더의 remote-tail\ (rt = remote tail, ws의 workspaces\·fld의 fld\ 와 같은 높이). 시험할 때는 이 변수를 임시 경로로 돌린다.
$global:rt_recent_file = Join-Path (Split-Path -Parent $PROFILE.CurrentUserCurrentHost) 'remote-tail\rt-recent.txt'
# 예전 위치(프로필 폴더 rt-recent.txt)에 남은 기록은 처음 한 번 새 위치로 옮긴다. 새 위치에 이미 있으면 손대지 않는다.
# 여러 pane이 동시에 프로필을 읽어 먼저 옮겨 간 경우에도 오류를 내지 않는다.
$rt_old_recent = Join-Path (Split-Path -Parent $PROFILE.CurrentUserCurrentHost) 'rt-recent.txt'
if ((Test-Path -LiteralPath $rt_old_recent) -and -not (Test-Path -LiteralPath $global:rt_recent_file)) {
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $global:rt_recent_file) -Force
    Move-Item -LiteralPath $rt_old_recent -Destination $global:rt_recent_file -ErrorAction Ignore
}
Remove-Variable rt_old_recent

function Add-RtRecent {
    # fnc-ignore
    # 방금 본 로그 경로를 기록한다. 파일이 길어지면 서버·경로별 마지막 기록만 남기고 줄인다.
    param([string]$Sv, [string]$Path)

    if ([string]::IsNullOrWhiteSpace($Sv) -or [string]::IsNullOrWhiteSpace($Path)) { return }

    $lock = $null
    try {
        # 덧붙이기만이면 겹쳐도 되지만, 줄이는 동안 다른 창이 덧붙인 줄은 사라지므로 한 창씩 한다.
        $lock = Enter-FileLock 'rt-recent' -TimeoutSec 10

        $line = "{0}`t{1}`t{2}" -f $Sv, $Path, (Get-Date).ToString('yyyy-MM-dd HH:mm')
        $dir = Split-Path -Parent $global:rt_recent_file
        if (-not [IO.Directory]::Exists($dir)) { $null = [IO.Directory]::CreateDirectory($dir) }
        Add-Content -LiteralPath $global:rt_recent_file -Value $line -Encoding utf8

        $all = @(Get-Content -LiteralPath $global:rt_recent_file -Encoding utf8)

        if ($all.Count -gt 300) {
            $keep = @(Get-RtRecent | Select-Object -First 100)
            [array]::Reverse($keep)
            Set-Content -LiteralPath $global:rt_recent_file -Encoding utf8 -Value @($keep | ForEach-Object { "{0}`t{1}`t{2}" -f $_.SV, $_.Path, $_.At })
        }
    }
    catch { }
    finally { Exit-FileLock $lock }
}

function Get-RtRecent {
    # fnc-ignore
    # 기억해 둔 로그 기록을 최근 순으로 돌려준다. 같은 서버·경로는 마지막 기록 하나만 남긴다.
    if (-not (Test-Path -LiteralPath $global:rt_recent_file)) { return }

    $lines = @(Get-Content -LiteralPath $global:rt_recent_file -Encoding utf8 -ErrorAction SilentlyContinue)
    $seen = @{}

    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $parts = ([string]$lines[$i]).Split("`t")
        if ($parts.Count -lt 2 -or -not $parts[0] -or -not $parts[1]) { continue }

        $key = "{0}`t{1}" -f $parts[0], $parts[1]
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true

        [pscustomobject]@{ SV = $parts[0]; Path = $parts[1]; At = $(if ($parts.Count -gt 2) { $parts[2] } else { '' }) }
    }
}

function Get-RtRecentChoices {
    # fnc-ignore
    # rt 선택 화면에 올릴 후보. 지금 서버에서 본 로그를 먼저, 다른 서버에서만 본 경로를 그 뒤에 놓는다.
    param([string]$Sv, [int]$Max = 15)

    $all = @(Get-RtRecent)
    $mine = @($all | Where-Object { $_.SV -eq $Sv })
    $taken = @{}
    foreach ($item in $mine) { $taken[$item.Path] = $true }

    $others = foreach ($item in $all) {
        if ($item.SV -eq $Sv -or $taken.ContainsKey($item.Path)) { continue }
        $taken[$item.Path] = $true
        $item
    }

    @($mine) + @($others | Where-Object { $_ }) | Select-Object -First $Max
}

function Test-RtInteractive {
    # fnc-ignore
    # 선택 화면을 띄워도 되는지(키 입력을 받을 수 있는지) 확인한다. (시험 때 이 함수만 바꿔 끼운다)
    -not [Console]::IsInputRedirected
}

function rt {
    # SV의 원격 로그를 실시간으로 따라 본다. 경로를 생략하면 최근에 본 로그에서 고른다. (-n 줄수, -p 패턴, -o 한 번만, -h 사용법, 종료 Ctrl+C)
    param(
        [Parameter(Position = 0)]
        [string]$Path,

        [Alias('n')][int]$Lines = 50,
        [Alias('p')][string]$Pattern,
        [Alias('o')][switch]$Once,
        [Alias('h')][switch]$Help
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        # 본 적이 있는 로그가 있으면 목록에서 고른다. 없거나(-h 포함) 키 입력을 못 받는 상황이면 사용법을 보여준다.
        $choices = @()

        if (-not $Help -and -not [string]::IsNullOrWhiteSpace([string]$global:SV) -and (Test-RtInteractive)) {
            $choices = @(Get-RtRecentChoices -Sv ([string]$global:SV))
        }

        if ($choices.Count -eq 0) {
            Write-Host "사용법: rt <원격 로그경로> [-n 줄수] [-p 패턴] [-o 한 번만]   (Tab 자동완성, 종료 Ctrl+C)" -ForegroundColor Yellow
            Write-Host "  예: rt /var/log/messages   /   rt app.log -p error   /   rt /var/log/secure -n 200 -o" -ForegroundColor DarkCyan
            Write-Host "  한 번 본 로그는 기억해 둔다 - 다음부터는 rt 만 입력해 목록에서 고를 수 있다 (옵션은 그대로: rt -p error)." -ForegroundColor DarkCyan
            return
        }

        $esc = [char]27
        $rows = foreach ($item in $choices) {
            $where = if ($item.SV -eq $global:SV) { $item.At } else { "다른 서버: {0}" -f $item.SV }
            "{0}  $esc[38;5;250m({1})$esc[0m" -f $item.Path, $where
        }

        $index = Select-TabPickerItem -Header ("최근에 본 로그 - {0}" -f $global:SV) -Rows @($rows) -Hint '↑↓ 이동 | Enter 선택 | Esc/q 취소'

        if ($index -lt 0) {
            Write-Host "취소했습니다." -ForegroundColor DarkCyan
            return
        }

        $Path = [string]$choices[$index].Path
    }
    elseif ($Help) {
        Write-Host "사용법: rt [원격 로그경로] [-n 줄수] [-p 패턴] [-o 한 번만]   (경로를 생략하면 최근에 본 로그에서 선택)" -ForegroundColor Yellow
        return
    }

    if (-not (Test-ScpReady)) { return }

    if ($Pattern -and $Pattern.Contains("'")) {
        Write-Error "패턴에 작은따옴표(')는 쓸 수 없습니다. 다른 표현으로 적어 주세요."
        return
    }

    # 원격 셸이 공백 경로를 쪼개지 않게 따옴표로 감싼다. ~는 따옴표 안에서 펼쳐지지 않아 $HOME으로 바꾼다. (rl과 같은 규칙)
    $resolved = Resolve-SvRemotePath -Path $Path
    $quoted = if ($resolved -eq '~' -or $resolved.StartsWith('~/')) { '"$HOME' + $resolved.Substring(1) + '"' } else { '"' + $resolved + '"' }

    # -F는 파일이 교체(로그 로테이션)돼도 이름을 다시 열어 계속 따라간다.
    $remoteCmd = "tail -n {0}{1} {2}" -f [Math]::Max(1, $Lines), $(if ($Once) { '' } else { ' -F' }), $quoted

    if ($Pattern) {
        # grep은 줄 단위로 바로 흘려보내야 실시간으로 보인다 (--line-buffered).
        $remoteCmd = "{0} | grep --line-buffered -i -- '{1}'" -f $remoteCmd, $Pattern
    }

    # 다른 명령으로 넘길 때(rt x -o | sls fail)는 색을 입히지 않고 문자열만 흘려보낸다.
    $piped = $MyInvocation.PipelinePosition -lt $MyInvocation.PipelineLength

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    if (-not $piped) {
        $note = if ($Once) { "최근 {0}줄" -f $Lines } else { "최근 {0}줄 + 따라가기 · Ctrl+C 종료" -f $Lines }
        if ($Pattern) { $note = "{0} · 필터 '{1}'" -f $note, $Pattern }

        Write-Host ("{0}tail:$esc[0m {1}{2}:{3}$esc[0m  {0}({4}:{5})$esc[0m" -f $sub, $head, $global:SV, $resolved, $global:SVIP, $global:SVPORT)
        Write-Host ("  {0}{1}$esc[0m" -f $sub, $note)
    }

    # 한글 로그가 깨지지 않게 받는 동안만 UTF-8로 바꾼다.
    $prevEncoding = [Console]::OutputEncoding

    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8

        # 로그가 쏟아질 때는 Write-Host가 병목이라(초당 8천 줄 수준) 콘솔에 직접 쓴다 - 6배 이상 빠르다.
        # 인코딩을 바꾸면 [Console]::Out이 다시 만들어지므로 바꾼 뒤에 잡고, 줄마다 바로 내보내 실시간성은 유지한다.
        $writer = [Console]::Out

        # 실제로 내용이 나온 로그만 기억한다 (오타 난 경로가 목록에 쌓이지 않게). SVDIR과 무관하게 다시 열리도록
        # 홈 기준 상대 경로는 ~/ 를 붙여 적는다. Ctrl+C로 끝나므로 첫 줄을 받는 순간에 기록한다.
        $remembered = $false
        $rememberAs = if ($resolved.StartsWith('/') -or $resolved.StartsWith('~')) { $resolved } else { "~/$resolved" }

        & ssh -o BatchMode=yes -o ConnectTimeout=5 -o RemoteCommand=none -o RequestTTY=no -p $global:SVPORT $global:SV $remoteCmd 2>&1 |
            ForEach-Object {
                if (-not $remembered -and ([string]$_) -notmatch '^(tail|ssh|grep): ') {
                    $remembered = $true
                    Add-RtRecent -Sv ([string]$global:SV) -Path $rememberAs
                }

                if ($piped) { [string]$_ } else { $writer.WriteLine((Format-RemoteLogLine -Line ([string]$_))) }
            }

        $writer.Flush()
    }
    finally {
        [Console]::OutputEncoding = $prevEncoding
    }
}

# up/dn/rr/rl 원격 경로 자동완성 공용: Tab을 누를 때마다 ssh로 원격 디렉터리 목록을 조회한다. (캐시 없음)
function Get-SshRemotePathCompletion {
    # fnc-ignore
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostAlias,

        [Parameter(Mandatory = $true)]
        [string]$Port,

        [string]$WordToComplete = '',

        [switch]$DirOnly,

        # $SVDIR 같은 기준 디렉터리 — 상대 경로 후보를 이 아래에서 찾는다.
        [string]$BaseDir = ''
    )

    $word = $WordToComplete.Trim("'`"")

    # 입력값을 "디렉터리 부분 + 이름 접두어"로 분리
    $slash = $word.LastIndexOf('/')
    $dir = if ($slash -ge 0) { $word.Substring(0, $slash + 1) } else { '' }
    $prefix = if ($slash -ge 0) { $word.Substring($slash + 1) } else { $word }

    # 기준 디렉터리($SVDIR)가 있고 입력이 /나 ~로 시작하지 않으면 그 아래에서 찾는다.
    # (완성 결과는 상대 경로 그대로 돌려줘야 up/dn이 다시 $SVDIR 기준으로 해석한다)
    $base = ''
    if (-not [string]::IsNullOrWhiteSpace($BaseDir) -and
        -not $word.StartsWith('/') -and -not $word.StartsWith('~')) {
        $base = $BaseDir.TrimEnd('/') + '/'
    }

    # 기준 디렉터리도 입력도 없으면 원격 홈, ~/ 시작이면 원격 $HOME으로 치환해서 조회한다.
    # ($HOME은 원격 셸에서 확장되어야 하므로 PS에서는 리터럴로 유지)
    if ([string]::IsNullOrEmpty($dir) -and [string]::IsNullOrEmpty($base)) {
        $remoteCmd = 'ls -1ap'
    }
    elseif ($dir.StartsWith('~/')) {
        $remoteCmd = 'ls -1ap -- "$HOME/' + $dir.Substring(2) + '"'
    }
    else {
        $remoteCmd = 'ls -1ap -- "' + $base + $dir + '"'
    }

    # config의 Host * 에 RemoteCommand(로그인 셸 유지용)가 걸려 있어도 명령 실행이 되도록 무효화한다.
    # 원격(리눅스) ls는 UTF-8인데 한국어 Windows 콘솔 기본 인코딩(CP949)으로 캡처하면 한글 파일명이
    # 깨지므로, 조회하는 동안만 콘솔 인코딩을 UTF-8로 바꾸고 끝나면 원래대로 복원한다.
    $prevEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $items = & ssh -o BatchMode=yes -o ConnectTimeout=3 -o RemoteCommand=none -o RequestTTY=no -p $Port $HostAlias "$remoteCmd 2>/dev/null" 2>$null
    }
    finally {
        [Console]::OutputEncoding = $prevEncoding
    }

    $found = 0

    if ($LASTEXITCODE -eq 0 -and $items) {
        foreach ($item in $items) {
            if ($item -in './', '../') { continue }
            if ($DirOnly -and -not $item.EndsWith('/')) { continue }
            if ($prefix -and -not $item.StartsWith($prefix, [System.StringComparison]::Ordinal)) { continue }

            # ls -p 덕분에 디렉터리는 끝에 / 가 붙어 이어서 탐색할 수 있다.
            $full = "$dir$item"
            $completionText = if ($full -match '\s') { "'$full'" } else { $full }
            $found++

            [System.Management.Automation.CompletionResult]::new(
                $completionText,
                $item,
                [System.Management.Automation.CompletionResultType]::ProviderItem,
                $full
            )
        }
    }

    # 원격에 맞는 후보가 없으면(조회 실패 포함) 입력한 글자를 그대로 돌려준다.
    # 아무것도 돌려주지 않으면 PowerShell이 로컬 파일 완성으로 넘어가, 원격 경로 자리에 로컬 경로가 들어간다
    # (예: /Tem 에서 Tab -> 이 PC의 C:\Temp). 빈 입력은 돌려줄 글자가 없어 그대로 둔다.
    if ($found -eq 0 -and $word) {
        $keep = if ($word -match '\s') { "'$word'" } else { $word }

        [System.Management.Automation.CompletionResult]::new(
            $keep,
            $word,
            [System.Management.Automation.CompletionResultType]::ParameterValue,
            '원격에 일치하는 경로가 없습니다'
        )
    }
}

# up은 업로드 대상이므로 디렉터리만, dn은 파일/디렉터리 모두 후보로 보여준다. (md5/sha256의 비교 대상도 디렉터리)
Register-ArgumentCompleter -CommandName up, dn, md5, sha256 -ParameterName RemotePath -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $sv = Get-Variable SV -Scope Global -ErrorAction SilentlyContinue
    $svport = Get-Variable SVPORT -Scope Global -ErrorAction SilentlyContinue

    if (-not $sv -or [string]::IsNullOrWhiteSpace([string]$sv.Value) -or
        -not $svport -or [string]::IsNullOrWhiteSpace([string]$svport.Value)) {
        return
    }

    Get-SshRemotePathCompletion -HostAlias $sv.Value -Port ([string]$svport.Value) -WordToComplete $wordToComplete `
        -DirOnly:($commandName -ne 'dn') -BaseDir ([string]$global:SVDIR)
}

# rr 첫 인자(원본)는 SV 기준 파일+디렉터리, 둘째 인자(대상)는 DST 기준 디렉터리만 보여준다.
Register-ArgumentCompleter -CommandName rr -ParameterName SourcePath -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $sv = Get-Variable SV -Scope Global -ErrorAction SilentlyContinue
    $svport = Get-Variable SVPORT -Scope Global -ErrorAction SilentlyContinue

    if (-not $sv -or [string]::IsNullOrWhiteSpace([string]$sv.Value) -or
        -not $svport -or [string]::IsNullOrWhiteSpace([string]$svport.Value)) {
        return
    }

    Get-SshRemotePathCompletion -HostAlias $sv.Value -Port ([string]$svport.Value) -WordToComplete $wordToComplete -BaseDir ([string]$global:SVDIR)
}

# sw는 기준 디렉터리 자체를 고르는 명령이라 $SVDIR을 적용하지 않고 원격 홈/절대경로에서 찾는다.
Register-ArgumentCompleter -CommandName sw, set-svdir -ParameterName Path -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $sv = Get-Variable SV -Scope Global -ErrorAction SilentlyContinue
    $svport = Get-Variable SVPORT -Scope Global -ErrorAction SilentlyContinue

    if (-not $sv -or [string]::IsNullOrWhiteSpace([string]$sv.Value) -or
        -not $svport -or [string]::IsNullOrWhiteSpace([string]$svport.Value)) {
        return
    }

    Get-SshRemotePathCompletion -HostAlias $sv.Value -Port ([string]$svport.Value) -WordToComplete $wordToComplete -DirOnly
}

Register-ArgumentCompleter -CommandName rr -ParameterName DestPath -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $dst = Get-Variable DST -Scope Global -ErrorAction SilentlyContinue
    $dstport = Get-Variable DSTPORT -Scope Global -ErrorAction SilentlyContinue

    if (-not $dst -or [string]::IsNullOrWhiteSpace([string]$dst.Value) -or
        -not $dstport -or [string]::IsNullOrWhiteSpace([string]$dstport.Value)) {
        return
    }

    Get-SshRemotePathCompletion -HostAlias $dst.Value -Port ([string]$dstport.Value) -WordToComplete $wordToComplete -DirOnly
}

# rl은 ls 옵션을 살리려고 $args로 받으므로 매개변수 이름이 없어 Native 완성기로 등록한다.
# SV 기준 파일+디렉터리 후보를 보여주고, -로 시작하는 단어(ls 옵션)는 완성하지 않는다.
Register-ArgumentCompleter -Native -CommandName rl -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)

    if ($wordToComplete.StartsWith('-')) { return }

    $sv = Get-Variable SV -Scope Global -ErrorAction SilentlyContinue
    $svport = Get-Variable SVPORT -Scope Global -ErrorAction SilentlyContinue

    if (-not $sv -or [string]::IsNullOrWhiteSpace([string]$sv.Value) -or
        -not $svport -or [string]::IsNullOrWhiteSpace([string]$svport.Value)) {
        return
    }

    Get-SshRemotePathCompletion -HostAlias $sv.Value -Port ([string]$svport.Value) -WordToComplete $wordToComplete -BaseDir ([string]$global:SVDIR)
}

# rt는 로그 파일 하나를 따라가는 명령이라 SV 기준 파일+디렉터리를 후보로 보여준다.
Register-ArgumentCompleter -CommandName rt -ParameterName Path -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $sv = Get-Variable SV -Scope Global -ErrorAction SilentlyContinue
    $svport = Get-Variable SVPORT -Scope Global -ErrorAction SilentlyContinue

    if (-not $sv -or [string]::IsNullOrWhiteSpace([string]$sv.Value) -or
        -not $svport -or [string]::IsNullOrWhiteSpace([string]$svport.Value)) {
        return
    }

    Get-SshRemotePathCompletion -HostAlias $sv.Value -Port ([string]$svport.Value) -WordToComplete $wordToComplete -BaseDir ([string]$global:SVDIR)
}

#########################################################
# SCP 파일 전송 / 원격 조회 (up/dn/rr/rl/rt/rs) 영역 End
#########################################################


#########################################################
# ssh 원격 관리 도움말 영역 Start
#########################################################
# 위 SSH/SCP 영역의 원격 명령(ss/sd/sb/xs/xd/c/auth/p/pt/rs/rb/sw/xw/rl/rt/up/dn/rr)을 사용 흐름 순서로 정리한 가이드.
# 원격 명령을 고치면 이 설명도 함께 갱신할 것. (구 ssh-help.ps1에서 프로필로 병합)

function Add-HelpHighlight {
    # fnc-ignore
    # 검색어와 일치하는 부분만 반전 표시로 감싼다. 색상 코드(ESC[..m) 안은 건드리지 않는다. (Show-HelpPager 전용)
    param([string]$Text, [string]$Term)

    if ([string]::IsNullOrEmpty($Term)) { return $Text }

    $esc = [char]27
    $pattern = "$esc\[[0-9;]*[A-Za-z]"

    # 색상 코드를 구분자로 쪼갠 뒤(캡처해서 그대로 유지) 본문 조각에서만 검색어를 강조한다.
    $parts = [regex]::Split($Text, "($pattern)")

    $result = foreach ($part in $parts) {
        if ($part -match "^$pattern$") {
            $part
        }
        else {
            [regex]::Replace($part, [regex]::Escape($Term), { param($m) "$esc[7m$($m.Value)$esc[27m" }, 'IgnoreCase')
        }
    }

    -join $result
}

function Show-HelpPager {
    # fnc-ignore
    # 대체 스크린 버퍼에 내용을 띄우고 스크롤 / 검색한다 (/ 검색, n·N 다음·이전 일치).
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$StatusHint = '↑↓ 스크롤 | / 검색 · n/N 이동 | ESC/q 닫기'
    )

    $esc = [char]27
    $prevCtrlC = [Console]::TreatControlCAsInput
    [Console]::TreatControlCAsInput = $true
    [Console]::Write("$esc[?1049h$esc[?25l")

    # 검색은 색상 코드를 걷어낸 본문으로 한다 (색 때문에 글자가 끊겨 보이지 않도록).
    $plain = @($Lines | ForEach-Object { $_ -replace "$esc\[[0-9;]*[A-Za-z]", '' })

    $term = ''      # 현재 검색어
    $hits = @()     # 검색어가 있는 줄 번호
    $hitIndex = -1  # 지금 보고 있는 일치 순번
    $notice = ''    # 상태줄에 한 번만 띄울 안내

    try {
        $top = 0
        while ($true) {
            $height = [Console]::WindowHeight - 1   # 마지막 줄은 상태 표시줄
            $maxTop = [Math]::Max(0, $Lines.Count - $height)
            if ($top -gt $maxTop) { $top = $maxTop }

            $sb = [System.Text.StringBuilder]::new()
            [void]$sb.Append("$esc[H")
            for ($i = 0; $i -lt $height; $i++) {
                $idx = $top + $i
                if ($idx -lt $Lines.Count) {
                    [void]$sb.Append((Add-HelpHighlight -Text $Lines[$idx] -Term $term))
                }
                [void]$sb.Append("$esc[K`n")
            }

            $shownTo = [Math]::Min($top + $height, $Lines.Count)
            $status = if ($notice) { $notice }
                elseif ($term) { "{0}  [검색: {1} - {2}/{3}]" -f $StatusHint, $term, ($hitIndex + 1), $hits.Count }
                else { $StatusHint }

            # 상태줄이 화면보다 길면 줄이 밀리므로 폭에 맞춰 자른다.
            $statusText = " {0}  ({1}-{2}/{3}줄) " -f $status, ($top + 1), $shownTo, $Lines.Count
            $limit = [Math]::Max(10, [Console]::WindowWidth - 1)
            if ($statusText.Length -gt $limit) { $statusText = $statusText.Substring(0, $limit) }

            [void]$sb.Append(("$esc[7m{0}$esc[0m$esc[K" -f $statusText))
            [Console]::Write($sb.ToString())

            $key = [Console]::ReadKey($true)
            $notice = ''

            if ($key.Key -eq [ConsoleKey]::C -and ($key.Modifiers -band [ConsoleModifiers]::Control)) {
                return
            }

            # 검색어 입력은 Read-Host로 받는다 (한글 IME 입력이 그대로 들어온다).
            if ($key.KeyChar -eq '/') {
                [Console]::Write(("$esc[{0};1H$esc[K$esc[?25h" -f ($height + 1)))
                [Console]::TreatControlCAsInput = $false
                $typed = Read-Host '검색'
                [Console]::TreatControlCAsInput = $true
                [Console]::Write("$esc[?25l")

                $term = ([string]$typed).Trim()
                $hits = @()
                $hitIndex = -1

                if ($term) {
                    $hits = @(for ($i = 0; $i -lt $plain.Count; $i++) {
                        if ($plain[$i].IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $i }
                    })

                    if ($hits.Count -eq 0) {
                        $notice = "일치하는 내용이 없습니다: $term"
                        $term = ''
                    }
                    else {
                        # 지금 보이는 위치 이후의 첫 일치부터 보여준다.
                        $hitIndex = [array]::FindIndex([int[]]$hits, [Predicate[int]] { param($h) $h -ge $top })
                        if ($hitIndex -lt 0) { $hitIndex = 0 }
                        $top = [Math]::Max(0, [Math]::Min($hits[$hitIndex] - 2, $maxTop))
                    }
                }

                continue
            }

            # n = 다음 일치, N = 이전 일치 (목록 끝에서 처음으로 돌아간다)
            if ($key.KeyChar -eq 'n' -or $key.KeyChar -eq 'N') {
                if ($hits.Count -eq 0) {
                    $notice = '검색어가 없습니다 (/ 로 검색)'
                }
                else {
                    $step = if ($key.KeyChar -ceq 'N') { -1 } else { 1 }
                    $hitIndex = ((($hitIndex + $step) % $hits.Count) + $hits.Count) % $hits.Count
                    $top = [Math]::Max(0, [Math]::Min($hits[$hitIndex] - 2, $maxTop))
                }

                continue
            }

            switch ($key.Key) {
                ([ConsoleKey]::UpArrow)   { if ($top -gt 0) { $top-- } }
                ([ConsoleKey]::DownArrow) { if ($top -lt $maxTop) { $top++ } }
                ([ConsoleKey]::K)         { if ($top -gt 0) { $top-- } }
                ([ConsoleKey]::J)         { if ($top -lt $maxTop) { $top++ } }
                ([ConsoleKey]::PageUp)    { $top = [Math]::Max(0, $top - $height) }
                ([ConsoleKey]::PageDown)  { $top = [Math]::Min($maxTop, $top + $height) }
                ([ConsoleKey]::Spacebar)  { $top = [Math]::Min($maxTop, $top + $height) }
                ([ConsoleKey]::Home)      { $top = 0 }
                ([ConsoleKey]::End)       { $top = $maxTop }
                ([ConsoleKey]::Escape)    { return }
                ([ConsoleKey]::Q)         { return }
            }
        }
    }
    finally {
        # 원래 화면으로 복귀 (이전 출력/히스토리는 그대로 유지된다)
        [Console]::Write("$esc[?1049l$esc[?25h")
        [Console]::TreatControlCAsInput = $prevCtrlC
    }
}

function ssh-help {
    # 원격 서버 선택/접속/파일 전송 명령 가이드를 새 화면에 표시한다. (↑↓/PgUp/PgDn 스크롤, / 검색·n/N 이동, ESC/q/Ctrl+C 닫기)
    $esc = [char]27
    $cmdWidth = 22

    $lines = [System.Collections.Generic.List[string]]::new()

    function Add-Title {
        # fnc-ignore
        param([string]$Text)
        $lines.Add('')
        $lines.Add("$esc[93m$Text$esc[0m")
    }

    function Add-Section {
        # fnc-ignore
        param([string]$Title)
        $lines.Add('')
        $lines.Add("$esc[36m  --- $Title ---$esc[0m")
    }

    function Get-DisplayWidth {
        # fnc-ignore
        # 한글 등 전각 문자는 터미널에서 두 칸을 차지하므로 PadRight(글자 수) 대신 이 폭으로 맞춘다.
        param([string]$Text)
        $width = 0
        foreach ($ch in $Text.ToCharArray()) {
            $code = [int]$ch
            if (($code -ge 0x1100 -and $code -le 0x115F) -or
                ($code -ge 0x2E80 -and $code -le 0xA4CF) -or
                ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
                ($code -ge 0xF900 -and $code -le 0xFAFF) -or
                ($code -ge 0xFE30 -and $code -le 0xFE6F) -or
                ($code -ge 0xFF00 -and $code -le 0xFF60) -or
                ($code -ge 0xFFE0 -and $code -le 0xFFE6)) {
                $width += 2
            }
            else {
                $width += 1
            }
        }
        $width
    }

    function Add-Cmd {
        # fnc-ignore
        param([string]$Cmd, [string]$Desc)
        $pad = [Math]::Max(1, $cmdWidth - (Get-DisplayWidth $Cmd))
        $lines.Add(("  $esc[92m{0}$esc[0m{1}{2}" -f $Cmd, (' ' * $pad), $Desc))
    }

    function Add-Note {
        # fnc-ignore
        param([string]$Text)
        $lines.Add(("  {0}$esc[96m{1}$esc[0m" -f (' ' * $cmdWidth), $Text))
    }

    function Add-Plain {
        # fnc-ignore
        param([string]$Text = '')
        $lines.Add($Text)
    }

    # ── 전체 흐름 ────────────────────────────────────────────────
    Add-Title "[ 전체 흐름 ]"
    Add-Plain "  $esc[92mss$esc[0m 서버 선택  ->  $esc[92mc$esc[0m 접속 / $esc[92msw$esc[0m 원격 경로 고정  ->  $esc[92mrl$esc[0m 목록 확인 / $esc[92mup dn$esc[0m 파일 전송"
    Add-Plain "  서버간 전송은 $esc[92msd$esc[0m 로 대상까지 고른 뒤 $esc[92mrr$esc[0m."
    Add-Plain "  상태 점검은 $esc[92mp$esc[0m ping -> $esc[92mpt$esc[0m 포트 -> $esc[92mrs$esc[0m 요약, 로그는 $esc[92mrt$esc[0m, 재부팅 감시는 $esc[92mrb$esc[0m."
    Add-Plain ""
    Add-Plain "  선택 상태는 프롬프트 윗줄에 표시된다 - SV | ID | IP | PORT | DIR (DST는 아래 줄)."

    # ── 1. 서버 선택 ─────────────────────────────────────────────
    Add-Title "[ 1. 서버 선택 ]"
    Add-Section "명령"
    Add-Cmd "ss [별칭]"        "작업 서버(SV) 선택. 인자 없으면 목록에서 방향키로 고른다"
    Add-Note "Tab: ssh config의 Host 별칭 자동완성"
    Add-Note "고르면 탭 제목도 SV 이름으로 바뀐다. tt/tb로 직접 정한 제목이 있으면 그대로 두고, xs로 해제하면 자동 제목도 함께 사라진다"
    Add-Note "직접 정한 제목을 tt '' 로 되돌리면 다음 ss부터 다시 자동으로 붙는다"
    Add-Cmd "sd [별칭]"        "전송 대상(DST) 선택 - rr 전용이며 up/dn/rl과는 무관"
    Add-Cmd "sb <SV> <DST>"    "SV와 DST를 한 번에 선택 (= ss + sd, 두 인자 모두 Tab 자동완성)"
    Add-Cmd "xs"               "SV 해제 (원격 작업 디렉터리 SVDIR도 함께 해제)"
    Add-Cmd "xd"               "DST 해제"
    Add-Cmd "ssh-config [패턴]" "ssh config의 Host 목록 (별칭 하나를 정확히 주면 그 Host의 설정 전체)"
    Add-Note "추가: ssh-config -a <별칭> <[사용자@]주소[:포트]> [-p 포트] [-i 키] [-From <기존 별칭>] - -a만 쓰면 항목마다 물어본다"
    Add-Note "수정: ssh-config -e <별칭> [-n 주소] [-u 사용자] [-p 포트] [-o 키=값] [-x 키] [-Rename 새별칭] - 옵션 없이 쓰면 항목마다 물어본다"
    Add-Note "삭제: ssh-config -d <별칭>... [-y] (그룹이 비면 그룹 머리도) / -d -g <그룹> = 그룹째 / -d -Empty = 빈 그룹 머리 모두. 고칠 때마다 config.bak-<시각>으로 백업(최근 5개), 새 Host는 Host * 앞에 넣는다"
    Add-Note "그룹: 주석 3줄(#####/# 이름/#####) 또는 1줄(### 이름 ###)을 그룹 머리로 읽어 목록을 그룹별로 보여준다. ssh-config -g <그룹> 으로 거르기"
    Add-Note "ssh-config -a ... -g <그룹> 은 그 그룹 끝에 넣는다(없는 그룹이면 새로 만듦). ssh-config -m = 커서로 Host·그룹 순서를 바꾸는 화면"

    Add-Section "설정되는 변수"
    Add-Cmd "`$SV  `$SVID"      "선택한 Host 별칭 / 접속 계정 (ssh -G의 User)"
    Add-Cmd "`$SVIP  `$SVPORT"  "실제 IP / 포트 - IP는 선택하는 시점에 1회만 조회한다"
    Add-Cmd "`$DST 계열"        "DST용 동일 구성 (`$DST/`$DSTID/`$DSTIP/`$DSTPORT)"
    Add-Note "SV와 DST는 서로 독립 - 한쪽을 바꿔도 다른 쪽은 유지된다"
    Add-Note "ss로 서버를 새로 고르면 이전 서버 기준의 SVDIR은 자동 해제된다"

    # ── 2. 접속 ──────────────────────────────────────────────────
    Add-Title "[ 2. 접속 / 세션 ]"
    Add-Cmd "c"                "선택된 SV로 ssh 접속 (= ssh-con, 시스템 ssh 사용) - 원격 TMOUT을 풀고 연다, c <명령·옵션>은 그대로 전달"
    Add-Note "뒤에 붙인 인자는 그대로 ssh로 전달된다 (예: c -L 8080:localhost:80)"
    Add-Note "sw로 원격 작업 디렉터리를 정해 두면 인자 없는 c는 접속 후 그 디렉터리에서 시작한다 (공백 있는 경로는 미지원)"
    Add-Cmd "auth [대상] [포트]" "공개키를 등록해 비밀번호 없이 접속하게 만든다"
    Add-Note "인자 없이 auth = 선택된 SV 대상. 사용법은 auth -h"
    Add-Note "예: auth user@10.0.0.5 2222  /  auth myhost (config 별칭은 포트 자동)"
    Add-Note "IP 재사용 등으로 호스트 키가 바뀐 서버는 known_hosts 항목을 자동 정리한 뒤 등록한다"
    Add-Cmd "keep-title [대상]" "원격 bash가 탭 이름을 덮어쓰지 않게 ~/.bashrc를 설정 (서버마다 한 번)"
    Add-Note "접속하면 프롬프트가 탭 제목을 바꿔 쓰는데, 그걸 막아 tb로 지정한 이름이 유지된다"
    Add-Note "bash 전용. 고치기 전에 원격 ~/.bashrc를 백업하고, 적용 후 새 셸에서 실제로 사라졌는지 확인한다 (제거: keep-title -r)"
    Add-Cmd "init-sv [대상] [포트]" "새 서버 초기 설정을 한 번에 (= auth 공개키 등록 + keep-title)"
    Add-Note "키 인증이 확인된 뒤에만 keep-title로 넘어간다. 인자 규칙은 auth와 같다"
    Add-Note "auth·keep-title을 따로 실행해도 되고, 이미 끝난 단계는 건너뛴다"
    Add-Note "여러 pane에서 한꺼번에 실행해도 known_hosts 정리·키 생성은 한 창씩 차례로 처리한다 (기다리는 창은 안내 후 이어서 진행)"
    Add-Cmd "p [대상]"         "ping 상태 감시 (= ping-watch, 대상을 생략하면 SVIP)"
    Add-Note "한 줄에서 갱신되고 상태가 바뀔 때만 기록이 남는다 (재부팅 확인용)"
    Add-Note "대상에 IP나 호스트명을 직접 줄 수 있다. -i 간격(초) -c 횟수, 종료는 Ctrl+C"
    Add-Cmd "ping-test"        "선택된 SVIP로 계속 ping (출력이 쌓이는 예전 방식)"
    Add-Cmd "pt [대상] [포트]"  "TCP 포트가 열렸는지 확인 - 열림/닫힘/무응답을 구분한다"
    Add-Note "대상·포트를 생략하면 SVIP와 SVPORT+22/80/443. pt 8080 처럼 포트만 줘도 된다"
    Add-Note "pt 22,80,443 (쉼표) / pt 8000-8010 (범위, 한 번에 64개까지) / -t 타임아웃(ms)"
    Add-Note "ping은 되는데 접속이 안 될 때 sshd가 떴는지 여기서 먼저 확인한다"
    Add-Cmd "rs [-w 초]"       "SV 상태 요약 - 가동시간·부하·메모리·디스크·상위 프로세스·접속자"
    Add-Note "/proc과 기본 명령만 쓰므로 갓 설치한 서버에서도 그대로 동작한다 (-n 프로세스 줄수)"
    Add-Note "rs -w 5 처럼 초를 주면 그 간격으로 같은 자리를 계속 갱신한다 (최소 1초, 종료 Ctrl+C)"
    Add-Note "갱신 중 조회가 실패하면 멈추지 않고 그 자리에 실패만 표시한다 - 재부팅 지켜볼 때 유용"
    Add-Cmd "rb"               "재부팅 감시 - SV가 내려갔다 올라오는 과정을 한 줄에서 지켜본다"
    Add-Note "다운 확인 -> 응답 재개 -> ssh 포트 열림 -> 로그인 확인 순서로 단계마다 기록을 남긴다"
    Add-Note "원격 셸에서 reboot을 친 뒤 빠져나와 실행한다 - 재부팅 명령을 보내지는 않는다"
    Add-Note "이미 내려간 뒤에 실행하면 복구만 지켜본다. -c 복구되면 바로 접속, -w 단계별 최대 대기(분, 기본 10)"
    Add-Cmd "d [-r|-l|-u|-d|-g|-t]" "현재 세션을 화면 분할로 복제 (= dup, 기본 -r 우측)"
    Add-Note "-g: 2x2 4분할 (세로 분할 후 양쪽을 가로 분할, 포커스는 원래 pane)"
    Add-Note "새 pane이 SV/DST/SVDIR 선택 상태를 그대로 이어받는다"
    Add-Note "-t: 지금 탭을 분할 모양·비율째 새 탭으로 복제 - pane마다 SV/DST/SVDIR·경로·제목·탭 색을 옮긴다"
    Add-Note "-t: 명령 실행 중(ssh 접속 등)인 pane은 상태를 못 읽어 홈 폴더의 빈 pane으로 열린다. 직접 만든 변수는 옮기지 않는다"
    Add-Cmd "ws"               "열린 탭/분할과 각 pane의 SV·경로를 저장했다가 그대로 다시 연다"
    Add-Note "ws (목록) / ws save <이름> [-m 메모] / ws show <이름> / ws load <이름> [-here] / ws rm <이름> / ws rename"
    Add-Note "저장은 새 탭에서 실행한다 - 그 탭은 스냅샷에서 빠진다. 탭 순서·분할 모양·분할 비율까지 복원된다"
    Add-Note "각 pane은 프로필을 읽을 때 감시기를 건다 - 프로필을 바꾼 뒤 기존 pane은 . $PROFILE 을 한 번 실행해야 저장 대상이 된다"
    Add-Note "명령 실행 중인 pane은 상태를 답할 수 없어 어느 pane인지 알려준다 (Ctrl+C로 멈춘 뒤 다시 저장, -f면 구조만 저장)"
    Add-Note "마지막 명령이 c(접속)인 pane이 있으면 저장 끝에 전부 다시 접속할지 묻는다 (Y면 ws load 때 그 pane들만 c 실행, n이면 체크 목록에서 골라 저장, -y면 묻지 않고 Y)"
    Add-Note "복원하면 SV/DST/SVDIR·작업 경로·제목·탭 색이 돌아오고, 실행 중이던 명령은 히스토리에 들어간다(위 화살표)"
    Add-Note "불러온 pane은 프롬프트 윗줄 win11 배지 옆에 작업공간 이름 배지가 붙는다 (dup·dup -t로 늘린 pane도 이어받는다)"
    Add-Cmd "fld"              "여러 폴더를 탐색기 한 창의 탭으로 열고, 탭 묶음을 세트로 저장해 다시 연다"
    Add-Note "fld (현재 폴더 열기) / fld <세트|경로>... / fld -l [세트] (목록·내용) / fld -s <세트> [-Force] / fld -a <세트> [경로...]"
    Add-Note "fld -rm <세트> <경로|번호>... / fld -del <세트> / 사용법은 fld -h"
    Add-Note "-o는 새 창 하나에 탭으로 연다(세트와 경로를 섞어도 된다). -s는 가장 앞의 탐색기 창에 열린 탭들을 저장한다"
    Add-Note "-a에서 경로를 생략하면 현재 위치. 내 PC 같은 특수 폴더는 따옴표로 감싼다 ('::{GUID}')"
    Add-Cmd "rsa-pubkey"       "로컬 공개키(id_rsa.pub) 내용을 출력한다"

    # ── 3. 원격 작업 디렉터리 ────────────────────────────────────
    Add-Title "[ 3. 원격 작업 디렉터리 (SVDIR) / 목록 조회 ]"
    Add-Plain "  매번 긴 원격 경로를 치지 않도록 기준 디렉터리를 세션에 고정한다."
    Add-Section "명령"
    Add-Cmd "sw <원격경로>"    "기준 디렉터리 지정 (원격에 실제로 있는지 확인한 뒤 설정)"
    Add-Note "Tab: 원격 디렉터리 자동완성 (원격 홈 또는 절대경로 기준)"
    Add-Cmd "sw"               "현재 설정값 확인"
    Add-Cmd "xw"               "해제 (기준이 다시 원격 홈으로 돌아간다)"

    Add-Section "목록 조회"
    Add-Cmd "rl [경로] [옵션]"  "SV의 원격 목록 (경로를 생략하면 SVDIR, 숨김 파일 항상 포함)"
    Add-Note "기본은 색상 짧은 목록(여러 열), rl -l 이면 상세 목록"
    Add-Note "아이콘·색은 짧은 목록과 상세 목록 모두 이 PC에서 입힌다 (서버에는 설치할 것이 없다)"
    Add-Note "Tab: SVDIR 안의 파일/디렉터리 후보"
    Add-Note "- 로 시작하는 인자는 ls 옵션: rl logs -t (최신순), rl -S (크기순)"
    Add-Note "rl '*.log' 처럼 와일드카드도 가능 (서버 셸이 펼친다)"

    Add-Section "로그 보기"
    Add-Cmd "rt [로그경로]"     "원격 로그를 실시간으로 따라 본다 (tail -F, 종료 Ctrl+C)"
    Add-Note "경로 없이 rt 만 입력하면 최근에 본 로그 목록에서 고른다 - 지금 서버에서 본 것이 먼저 나온다 (rt -p error 처럼 옵션은 그대로)"
    Add-Note "내용이 실제로 나온 로그만 기억한다. 기록은 이 PC의 프로필 폴더 remote-tail\rt-recent.txt"
    Add-Note "ERROR/FATAL 빨강, WARN 노랑, DEBUG/TRACE 흐리게, INFO/NOTICE는 수준 표시만 흐리게"
    Add-Note "줄 맨 앞(또는 시각 뒤)의 수준 표시를 먼저 본다 - Info 줄이 본문의 error 때문에 빨개지지 않는다"
    Add-Note "수준 표시가 없는 줄은 낱말(error/fail/denied 등)로 판단하고, 맨 앞 시각은 흐리게 - 색은 모두 이 PC에서 입힌다"
    Add-Note "-n 처음 보여줄 줄수(기본 50) / -p 패턴 필터(대소문자 무시) / -o 따라가지 않고 한 번만"
    Add-Note "Tab: SVDIR 기준 자동완성. 권한이 필요한 로그는 접속 계정에 읽기 권한이 있어야 한다"

    Add-Section "경로 해석 규칙"
    Add-Cmd "test.txt"         "상대 경로 -> SVDIR 기준 (SVDIR이 없으면 원격 홈)"
    Add-Cmd "sub/a.log"        "하위 경로도 동일"
    Add-Cmd "/var/log/a.log"   "/ 로 시작하면 SVDIR을 벗어난다"
    Add-Cmd "~/a.log"          "~ 로 시작하면 원격 홈 기준 - 역시 SVDIR 무시"
    Add-Note "up / dn / rr(1번째 인자) / rl과 자동완성 모두 같은 규칙을 따른다"

    # ── 4. 파일 전송 ─────────────────────────────────────────────
    Add-Title "[ 4. 파일 전송 ]"
    Add-Cmd "up <로컬> [원격]"  "로컬 -> SV. 원격 경로를 생략하면 SVDIR로 올린다"
    Add-Note "여러 개는 쉼표로: up a.tar,b.tar,c.sh [원격]  (공백으로 띄운 둘째 인자는 항상 원격 경로)"
    Add-Note "Tab(2번째 인자): 원격 디렉터리만 후보로 표시. 쉼표 뒤에서도 Tab이 그대로 된다"
    Add-Cmd "dn <원격>"        "SV -> 로컬 ~/Downloads"
    Add-Note "여러 개는 쉼표로: dn a.log,b.log  (한 번의 scp로 받는다)"
    Add-Note "Tab: SVDIR 안의 파일/디렉터리 후보"
    Add-Cmd "md5 <파일> [-r]"   "로컬 파일 해시. -r이면 SV에 있는 같은 이름의 파일과 비교한다 (SHA256은 sha256)"
    Add-Note "md5 a.tar,b.tar / md5 *.rpm 처럼 여러 개 가능. 출력은 리눅스 md5sum과 같은 소문자"
    Add-Note "-r 뒤에 원격 디렉터리를 적을 수 있다. 생략하면 up이 올리는 곳(SVDIR, 없으면 원격 홈)에서 찾는다"
    Add-Cmd "rr <원본> [대상]"  "SV -> DST 서버간 전송 (로컬을 거치는 scp -3)"
    Add-Note "대상을 생략하면 DST의 홈(~/). SV와 DST가 모두 선택돼 있어야 한다"
    Add-Note "Tab: 1번째 인자는 SV 경로, 2번째 인자는 DST 디렉터리"

    Add-Section "공통 동작"
    Add-Cmd "디렉터리"          "원격 경로가 디렉터리면 자동으로 -r (재귀 전송)"
    Add-Cmd "와일드카드"        "up *.tar, dn '*.log' 처럼 여러 파일을 한 번에 (쉼표 나열과 섞어 써도 된다)"
    Add-Note "원격 와일드카드는 서버 셸이 펼치므로 따옴표로 감싸는 편이 안전하다"
    Add-Cmd "포트"             "config 별칭이 포트를 공급하므로 따로 지정할 필요 없다"

    # ── 5. 사용 예시 ─────────────────────────────────────────────
    Add-Title "[ 5. 사용 예시 ]"
    Add-Section "새 서버 처음 붙이기"
    Add-Plain "    ssh-config -a newhost root@10.0.0.5   # ssh config에 Host 등록"
    Add-Plain "    ss newhost          # 서버 선택"
    Add-Plain "    init-sv             # 공개키 등록 -> 탭 제목 보호까지 한 번에"
    Add-Plain "    rs                  # 올라온 서버 상태 요약으로 접속 확인"
    Add-Section "로그 한 개 받아오기"
    Add-Plain "    ss myhost           # 서버 선택"
    Add-Plain "    sw /var/log         # 기준 경로 고정"
    Add-Plain "    rl -t               # /var/log 목록을 최신순으로 확인"
    Add-Plain "    dn mes<Tab>         # /var/log 안에서 자동완성 -> dn messages"
    Add-Section "패치 파일 올리고 확인하기"
    Add-Plain "    up patch.tar        # sw로 잡아둔 경로로 업로드"
    Add-Plain "    md5 patch.tar -r    # 올라간 파일이 로컬과 같은지 해시로 확인"
    Add-Plain "    c                   # 같은 서버에 접속해 확인"
    Add-Section "서버에서 서버로 옮기기"
    Add-Plain "    ss srchost          # 원본 서버"
    Add-Plain "    sd dsthost          # 대상 서버"
    Add-Plain "    sb srchost dsthost  # 위 두 줄을 한 번에"
    Add-Plain "    rr backup.tar ~/    # 원본:backup.tar -> 대상:~/"

    Add-Section "재부팅 점검"
    Add-Plain "    ss myhost           # 서버 선택"
    Add-Plain "    c                   # 접속해서 reboot 실행 -> 연결이 끊기면 빠져나온다"
    Add-Plain "    rb                  # 다운 -> 복구를 한 줄로 지켜본다"
    Add-Plain "    pt                  # 서비스 포트까지 확인"
    Add-Plain "    rs                  # 올라온 서버 상태 요약"
    Add-Section "장애 로그 확인"
    Add-Plain "    rt /var/log/messages -p error   # error 줄만 실시간으로"
    Add-Plain "    rt                              # 다음부터는 최근에 본 로그 목록에서 선택"

    # ── 6. 문제 해결 ─────────────────────────────────────────────
    Add-Title "[ 6. 자주 겪는 문제 ]"
    Add-Cmd "자동완성이 로컬 경로" "SV(rr 대상은 DST)를 선택하지 않은 상태 - ss / sd 로 먼저 선택"
    Add-Cmd "Tab을 눌러도 그대로" "원격에 그 이름으로 시작하는 경로가 없다 (리눅스는 대소문자 구분). 전혀 안 되면 키 인증 문제 - auth 실행"
    Add-Cmd "변수 미설정 안내"    "up/dn/rl은 ss가, rr은 ss + sd가 모두 필요하다"
    Add-Cmd "호스트 키 경고"     "REMOTE HOST IDENTIFICATION HAS CHANGED - auth가 자동 정리한다"
    Add-Note "수동으로 지우려면 del-host <IP> (지울 항목이 있을 때만 known_hosts 백업 - 최근 5개 유지)"
    Add-Cmd "ping 되는데 접속 불가" "pt로 포트 확인 - sshd 기동 전이면 잠시 후 다시 시도"
    Add-Cmd "rb가 안 끝날 때"    "다운을 못 잡으면 재부팅 전이거나 ping이 막힌 경우 - pt로 포트 확인"
    Add-Cmd "전체 명령 목록"     "fnc (함수 목록) / fnc-alias (alias 목록)"

    Add-Plain ""
    Show-HelpPager -Lines $lines
}

#########################################################
# ssh 원격 관리 도움말 영역 End
#########################################################


#########################################################
# 터미널 세션 복제 (dup) 영역 Start
#########################################################

function dup # 현재 세션($SV, 작업 경로)을 복제해 화면 분할 (-r 우측 | -l 좌측 | -u 상단 | -d 하단 | -g 4분할 | -t 탭 통째로 새 탭에, 기본 -r)
{
    param(
        [Alias('r')][switch]$Right,
        [Alias('l')][switch]$Left,
        [Alias('u')][switch]$Up,
        [Alias('d')][switch]$Down,
        [Alias('g')][switch]$Grid,
        [Alias('t')][switch]$Tab
    )

    if (@($Right, $Left, $Up, $Down, $Grid, $Tab).Where({ $_ }).Count -gt 1) {
        Write-Host "사용법: dup [-r|-l|-u|-d|-g|-t]  (하나만, 생략하면 -r 우측, -g는 2x2 4분할, -t는 지금 탭을 분할째 새 탭으로)" -ForegroundColor Yellow
        return
    }

    if (-not (Get-Command wt -ErrorAction SilentlyContinue)) {
        Write-Error "wt(Windows Terminal)를 찾을 수 없습니다. Windows Terminal 설치를 확인해 주세요."
        return
    }
    if (-not $env:WT_SESSION) {
        Write-Host "Windows Terminal 안에서 실행할 때만 분할할 수 있습니다." -ForegroundColor Yellow
        return
    }

    # 탭 복제는 다른 pane의 상태까지 읽어야 해서 작업공간(ws)의 화면 읽기·복원을 그대로 쓴다.
    if ($Tab) {
        Copy-WsActiveTab
        return
    }

    # wt가 띄우는 새 pane은 현재 쉘의 변수/환경을 물려받지 않으므로,
    # 세션 상태를 임시 스크립트에 담아 새 pane이 프로필 로드 후 실행하게 한다.
    # (프로필에 정의된 alias/function은 새 pane이 프로필을 읽으면서 자동 적용된다)
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($name in 'SV', 'SVID', 'SVIP', 'SVDIR', 'DST', 'DSTID', 'DSTIP') {
        $var = Get-Variable $name -Scope Global -ErrorAction SilentlyContinue
        if ($var -and $null -ne $var.Value) {
            $lines.Add(("`$global:{0} = '{1}'" -f $name, ([string]$var.Value -replace "'", "''")))
        }
    }
    foreach ($name in 'SVPORT', 'DSTPORT') {
        $port = Get-Variable $name -Scope Global -ErrorAction SilentlyContinue
        if ($port -and $null -ne $port.Value) {
            $lines.Add(("`$global:{0} = {1}" -f $name, [int]$port.Value))
        }
    }
    foreach ($name in 'OMP_SV', 'OMP_SVID', 'OMP_SVIP', 'OMP_SVPORT', 'OMP_SVDIR', 'OMP_DST', 'OMP_DSTID', 'OMP_DSTIP', 'OMP_DSTPORT', 'OMP_TITLE', 'OMP_TITLE_AUTO', 'OMP_TABCOLOR', 'OMP_WS') {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value) {
            $lines.Add(("`$env:{0} = '{1}'" -f $name, ($value -replace "'", "''")))
        }
    }
    # 탭은 활성 pane의 제목/색을 따르므로 새 pane에도 같은 탭 색을 적용한다 (제목은 omp가 OMP_TITLE로 쓴다).
    if ($env:OMP_TABCOLOR) {
        $lines.Add('Write-TabColorSequence $env:OMP_TABCOLOR')
    }
    if ($global:SV) {
        $lines.Add(("Write-Host 'dup: `$SV={0} 세션을 복제했습니다.' -ForegroundColor DarkCyan" -f ([string]$global:SV -replace "'", "''")))
    }
    $lines.Add('Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue')

    # 새 pane마다 init 스크립트를 실행한 뒤 스스로 지우므로, 만들 pane 수만큼 사본을 둔다.
    $paneCount = if ($Grid) { 3 } else { 1 }
    $initPaths = @(for ($i = 0; $i -lt $paneCount; $i++) {
        $path = Join-Path ([IO.Path]::GetTempPath()) ("dup_{0}.ps1" -f [guid]::NewGuid().ToString('N'))
        Set-Content -LiteralPath $path -Value $lines -Encoding utf8BOM
        $path
    })

    # 새 pane은 현재와 같은 쉘 실행 파일, 같은 작업 경로로 시작한다.
    $cwd = if ($PWD.Provider.Name -eq 'FileSystem') { $PWD.ProviderPath } else { $HOME }
    $shell = (Get-Process -Id $PID).Path

    if ($Grid) {
        # 4분할(2x2): 세로 분할로 우측 pane을 만들고 그 pane을 가로 분할한 뒤,
        # 좌측(원래 pane)으로 포커스를 옮겨 가로 분할한다. 새 pane이 포커스를 가져가므로 마지막에 원래 pane(좌상단)으로 돌아온다.
        $wtArgs = @(
            'split-pane', '-V', '-d', $cwd, $shell, '-NoExit', '-File', $initPaths[0], ';',
            'split-pane', '-H', '-d', $cwd, $shell, '-NoExit', '-File', $initPaths[1], ';',
            'move-focus', 'left', ';',
            'split-pane', '-H', '-d', $cwd, $shell, '-NoExit', '-File', $initPaths[2], ';',
            'move-focus', 'up'
        )
    }
    else {
        # wt split-pane은 새 pane을 우측(-V)/하단(-H)에만 만들 수 있으므로,
        # 좌측/상단은 분할 직후 swap-pane으로 기존 pane과 자리를 맞바꿔 구현한다.
        $splitDir = if ($Up -or $Down) { '-H' } else { '-V' }
        $wtArgs = @('split-pane', $splitDir, '-d', $cwd, $shell, '-NoExit', '-File', $initPaths[0])
        if ($Left) { $wtArgs += ';', 'swap-pane', 'left' }
        elseif ($Up) { $wtArgs += ';', 'swap-pane', 'up' }
    }

    & wt -w 0 @wtArgs
    if ($LASTEXITCODE -ne 0) {
        $initPaths | ForEach-Object { Remove-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue }
        Write-Error ("pane 분할에 실패했습니다 (exit code: {0})" -f $LASTEXITCODE)
    }
}

function d {
    # alias-fn: 현재 세션을 복제해 화면 분할한다. (= dup, -r/-l/-u/-d/-g/-t 인자 그대로 전달)
    dup @args
}

#########################################################
# 터미널 세션 복제 (dup) 영역 End
#########################################################


#########################################################
# 터미널 탭 제목 / 색상 (tt/tc/tb) 영역 Start
#########################################################
# WT 탭은 활성 pane의 제목과 탭 색을 따른다.
# - 제목: OSC 2. WT pwsh 프로필들에 suppressApplicationTitle=false가 필요하고,
#   oh-my-posh가 프롬프트마다 console_title_template({{ .Env.OMP_TITLE }})로 다시 쓰므로 상태는 $env:OMP_TITLE에 둔다.
#   빈 제목을 보내면 WT가 프로필 이름으로 되돌린다.
# - 탭 색: WT 팔레트 264번(FRAME_BACKGROUND)이 탭 배경색이라 OSC 4로 RGB를 넣고 OSC 104로 되돌린다.
#   --tabColor로 연 탭이나 탭 우클릭으로 색을 고른 탭은 WT가 그 색을 우선한다. 상태는 $env:OMP_TABCOLOR.
# 두 값 모두 dup이 새 pane에 넘겨, 분할 후 포커스가 옮겨가도 탭 모양이 유지된다.

function Get-TabColorPalette {
    # fnc-ignore
    # tc 색 목록 (Id는 입력/자동완성용, Name은 표시용). 프롬프트 팔레트 계열로 맞췄다. Hex가 비면 기본(색 없음).
    @(
        [pscustomobject]@{ Id = 'default'; Name = '기본';     Hex = '' }
        [pscustomobject]@{ Id = 'red';     Name = '빨강';     Hex = '#FF2740' }
        [pscustomobject]@{ Id = 'coral';   Name = '코랄';     Hex = '#E76F51' }
        [pscustomobject]@{ Id = 'orange';  Name = '주황';     Hex = '#F4A261' }
        [pscustomobject]@{ Id = 'yellow';  Name = '황색';     Hex = '#E9C46A' }
        [pscustomobject]@{ Id = 'green';   Name = '초록';     Hex = '#90BE6D' }
        [pscustomobject]@{ Id = 'teal';    Name = '청록';     Hex = '#2EC4B6' }
        [pscustomobject]@{ Id = 'sky';     Name = '하늘';     Hex = '#5BC0EB' }
        [pscustomobject]@{ Id = 'blue';    Name = '파랑';     Hex = '#3A86FF' }
        [pscustomobject]@{ Id = 'purple';  Name = '보라';     Hex = '#B06CF5' }
        [pscustomobject]@{ Id = 'lilac';   Name = '라일락';   Hex = '#D19BFF' }
        [pscustomobject]@{ Id = 'pink';    Name = '분홍';     Hex = '#F28FAD' }
        [pscustomobject]@{ Id = 'slate';   Name = '슬레이트'; Hex = '#8D99AE' }
        [pscustomobject]@{ Id = 'gray';    Name = '회색';     Hex = '#4A4F5A' }
    )
}

function Write-TabColorSequence {
    # fnc-ignore
    # 현재 pane의 탭 색을 바꾼다. 빈 값이면 원래 색(없음)으로 되돌린다.
    param([string]$Hex)

    $esc = [char]27

    if ([string]::IsNullOrWhiteSpace($Hex)) {
        [Console]::Write("$esc]104;264$esc\")
        return
    }

    $h = $Hex.TrimStart('#')
    [Console]::Write(("$esc]4;264;rgb:{0}/{1}/{2}$esc\" -f $h.Substring(0, 2), $h.Substring(2, 2), $h.Substring(4, 2)))
}

function Write-TabTitleSequence {
    # fnc-ignore
    # 현재 pane의 제목을 바꾼다. 빈 값이면 WT가 프로필 이름으로 되돌린다.
    param([string]$Title)

    $esc = [char]27
    $clean = $Title -replace '[\x00-\x1f\x7f]', ''
    [Console]::Write("$esc]2;$clean$esc\")
}

function Select-TabPickerItem {
    # fnc-ignore
    # tt/tc 공용 선택 화면. 대체 화면 버퍼에 목록을 띄우고 커서가 움직일 때마다 OnMove로 탭에 바로 미리보기한다.
    # 선택한 번호를 돌려주고, Esc/q/Ctrl+C로 나가면 OnCancel로 원래 모양을 되돌린 뒤 -1을 돌려준다.
    param(
        [string]$Header,
        [string[]]$Rows,
        [int]$StartIndex = 0,
        [scriptblock]$OnMove,
        [scriptblock]$OnCancel,
        [string]$Hint = '↑↓ 이동 (탭에 바로 미리보기) | Enter 적용 | Esc/q 취소'
    )

    $esc = [char]27
    $pos = $StartIndex
    $chosen = -1

    [Console]::Write("$esc[?1049h$esc[?25l")

    try {
        while ($true) {
            if ($OnMove) { & $OnMove $pos }

            $sb = [System.Text.StringBuilder]::new()
            [void]$sb.Append("$esc[H$esc[2J")
            [void]$sb.Append("$esc[93m$Header$esc[0m`n")
            [void]$sb.Append("$esc[38;5;250m  $Hint$esc[0m`n`n")

            for ($i = 0; $i -lt $Rows.Count; $i++) {
                $cursor = if ($i -eq $pos) { "$esc[92m>$esc[0m" } else { ' ' }
                [void]$sb.Append((" {0} {1}$esc[0m`n" -f $cursor, $Rows[$i]))
            }

            [Console]::Write($sb.ToString())

            switch (Read-SshPickerKey) {
                'UpArrow'   { $pos = ($pos - 1 + $Rows.Count) % $Rows.Count }
                'DownArrow' { $pos = ($pos + 1) % $Rows.Count }
                'Enter'     { $chosen = $pos; return $chosen }
                'Escape'    { return -1 }
                'Q'         { return -1 }
            }
        }
    }
    finally {
        # Ctrl+C로 중단돼도 화면과 탭 모양을 원래대로 돌린다.
        [Console]::Write("$esc[?1049l$esc[?25h")
        if ($chosen -lt 0 -and $OnCancel) { & $OnCancel }
    }
}

function set-tabcolor
{
    # 현재 탭 색상을 바꾼다. 인자 없으면 색 견본 목록에서 선택, 이름(Tab 완성)/RRGGBB 지정, default: 원래대로. (축약: tc, 제목까지 한 번에: tb)
    # 적용하면 $true, 취소·실패면 $false를 돌려준다 (tb가 다음 단계로 갈지 판단).
    param(
        [Parameter(Position = 0)]
        [string]$Color
    )

    if (-not $env:WT_SESSION) {
        Write-Host "Windows Terminal 안에서 실행할 때만 탭 색을 바꿀 수 있습니다." -ForegroundColor Yellow
        return $false
    }

    $esc = [char]27
    $palette = @(Get-TabColorPalette)
    $current = [string]$env:OMP_TABCOLOR

    if ($Color) {
        # 셸에서 #은 주석 시작이라 RRGGBB만 입력해도 되게 한다 ('#RRGGBB'처럼 따옴표로 감싸도 된다).
        if ($Color -match '^#?[0-9A-Fa-f]{6}$') {
            $picked = [pscustomobject]@{ Id = 'custom'; Name = '사용자 지정'; Hex = '#' + $Color.TrimStart('#').ToUpper() }
        }
        else {
            $picked = $palette | Where-Object { $_.Id -eq $Color -or $_.Name -eq $Color } | Select-Object -First 1
        }

        if (-not $picked) {
            Write-Host ("알 수 없는 색입니다: {0}  (tc 만 입력하면 목록, 이름은 Tab 자동완성, RRGGBB 직접 지정 가능)" -f $Color) -ForegroundColor Yellow
            return $false
        }
    }
    else {
        $rows = foreach ($p in $palette) {
            $swatch = if ($p.Hex) {
                $h = $p.Hex.TrimStart('#')
                "$esc[48;2;{0};{1};{2}m      $esc[0m" -f [Convert]::ToInt32($h.Substring(0, 2), 16), [Convert]::ToInt32($h.Substring(2, 2), 16), [Convert]::ToInt32($h.Substring(4, 2), 16)
            }
            else {
                "$esc[38;5;250m  --  $esc[0m"
            }
            $isCurrent = ($p.Hex -and $p.Hex -eq $current) -or (-not $p.Hex -and -not $current)
            $mark = if ($isCurrent) { "  $esc[92m(현재)$esc[0m" } else { '' }
            # 한글은 두 칸이라 정렬 칸(-8)에는 영문/숫자만 넣고 설명은 맨 뒤에 붙인다.
            $nameText = if ($p.Hex) { $p.Name } else { "{0} (색 없음)" -f $p.Name }
            "{0}  {1,-8} {2,-8} {3}{4}" -f $swatch, $p.Id, $p.Hex, $nameText, $mark
        }

        $start = [Math]::Max(0, [array]::FindIndex($palette, [Predicate[object]] { param($p) ($p.Hex -and $p.Hex -eq $current) -or (-not $p.Hex -and -not $current) }))

        $index = Select-TabPickerItem -Header '탭 색상 선택' -Rows $rows -StartIndex $start `
            -OnMove { param($i) Write-TabColorSequence $palette[$i].Hex } `
            -OnCancel { Write-TabColorSequence $current }

        if ($index -lt 0) {
            Write-Host "탭 색상 변경을 취소했습니다." -ForegroundColor DarkCyan
            return $false
        }

        $picked = $palette[$index]
    }

    Write-TabColorSequence $picked.Hex

    if ($picked.Hex) {
        $env:OMP_TABCOLOR = $picked.Hex
        Write-Host ("탭 색상: {0} {1} ({2})" -f $picked.Id, $picked.Name, $picked.Hex) -ForegroundColor Green
    }
    else {
        Remove-Item 'Env:OMP_TABCOLOR' -ErrorAction SilentlyContinue
        Write-Host "탭 색상을 원래대로 되돌렸습니다." -ForegroundColor Green
    }

    return $true
}

function set-tabtitle
{
    # 현재 탭 제목을 바꾼다. 인자 없으면 후보 목록(직접 입력/SV/SV+경로/현재 폴더/기본)에서 선택, '' = 프로필 이름. (축약: tt, 색까지 한 번에: tb)
    # 적용하면 $true, 취소·실패면 $false를 돌려준다 (tb가 다음 단계로 갈지 판단).
    param(
        [Parameter(Position = 0)]
        [string]$Title
    )

    if (-not $env:WT_SESSION) {
        Write-Host "Windows Terminal 안에서 실행할 때만 탭 제목을 바꿀 수 있습니다." -ForegroundColor Yellow
        return $false
    }

    $current = [string]$env:OMP_TITLE

    # 빈 문자열을 명시하면 기본(프로필 이름)으로, 아예 생략하면 목록에서 고른다.
    if (-not $PSBoundParameters.ContainsKey('Title')) {
        # 라벨은 한글 폭(2칸)을 감안해 12칸에 맞춰 둔다.
        $items = [System.Collections.Generic.List[object]]::new()
        $items.Add([pscustomobject]@{ Label = '직접 입력   '; Title = $null })

        if (-not [string]::IsNullOrWhiteSpace($global:SV)) {
            $items.Add([pscustomobject]@{ Label = 'SV 별칭     '; Title = [string]$global:SV })

            if (-not [string]::IsNullOrWhiteSpace($global:SVDIR)) {
                $items.Add([pscustomobject]@{ Label = 'SV + 경로   '; Title = ("{0}:{1}" -f $global:SV, $global:SVDIR) })
            }
        }

        $folder = Split-Path -Leaf $PWD.ProviderPath
        if ($folder) {
            $items.Add([pscustomobject]@{ Label = '현재 폴더   '; Title = $folder })
        }

        $items.Add([pscustomobject]@{ Label = '기본        '; Title = '' })

        $esc = [char]27
        $rows = foreach ($item in $items) {
            $text = if ($null -eq $item.Title) { "$esc[38;5;250m새 제목을 입력한다$esc[0m" }
                elseif ($item.Title -eq '') { "$esc[38;5;250m프로필 이름으로 되돌린다$esc[0m" }
                else { $item.Title }
            $mark = if ($null -ne $item.Title -and $item.Title -eq $current) { "  $esc[92m(현재)$esc[0m" } else { '' }
            "{0}{1}{2}" -f $item.Label, $text, $mark
        }

        # 제목을 정한 적이 있으면 그 줄에서, 없으면 직접 입력 줄에서 시작한다.
        $start = if ($current) { [Math]::Max(0, $items.FindIndex([Predicate[object]] { param($item) $item.Title -eq $current })) } else { 0 }

        # 직접 입력 줄에서는 입력 전이라 현재 제목을 그대로 보여준다.
        $index = Select-TabPickerItem -Header '탭 제목 선택' -Rows $rows -StartIndex $start `
            -OnMove { param($i) Write-TabTitleSequence $(if ($null -eq $items[$i].Title) { $current } else { $items[$i].Title }) } `
            -OnCancel { Write-TabTitleSequence $current }

        if ($index -lt 0) {
            Write-Host "탭 제목 변경을 취소했습니다." -ForegroundColor DarkCyan
            return $false
        }

        # $Title은 [string]이라 $null을 넣으면 ''(기본)로 바뀌므로, 직접 입력 판별은 형 없는 변수로 한다.
        $choice = $items[$index].Title

        if ($null -eq $choice) {
            $choice = Read-Host "탭 제목 (빈 값이면 취소)"
            if ([string]::IsNullOrWhiteSpace($choice)) {
                Write-TabTitleSequence $current
                Write-Host "탭 제목 변경을 취소했습니다." -ForegroundColor DarkCyan
                return $false
            }
        }

        $Title = $choice
    }

    Write-TabTitleSequence $Title

    # 직접 정한 제목이므로 자동 표시를 뗀다 - 이후 ss로 서버를 바꿔도 이 제목이 유지된다.
    # (제목을 기본으로 되돌리면 다음 ss부터 다시 SV 이름이 자동으로 들어간다)
    Remove-Item 'Env:OMP_TITLE_AUTO' -ErrorAction SilentlyContinue

    if ($Title) {
        $env:OMP_TITLE = $Title
        Write-Host ("탭 제목: {0}" -f $Title) -ForegroundColor Green
    }
    else {
        Remove-Item 'Env:OMP_TITLE' -ErrorAction SilentlyContinue
        Write-Host "탭 제목을 프로필 이름으로 되돌렸습니다." -ForegroundColor Green
    }

    return $true
}

function tc {
    # alias-fn: 현재 탭 색상을 바꾼다. (= set-tabcolor, 인자 없으면 색 견본 목록, default: 원래대로)
    param(
        [Parameter(Position = 0)]
        [string]$Color
    )

    $null = set-tabcolor -Color $Color
}

function tt {
    # alias-fn: 현재 탭 제목을 바꾼다. (= set-tabtitle, 인자 없으면 후보 목록, 인자는 공백 포함 그대로 제목)
    # 따옴표 없이 여러 단어를 쓰도록 param 대신 $args를 이어 붙인다.
    if ($args.Count -gt 0) {
        $null = set-tabtitle -Title ((@($args) | ForEach-Object { [string]$_ }) -join ' ')
    }
    else {
        $null = set-tabtitle
    }
}

function tb {
    # alias-fn: 탭 제목과 색상을 한 번에 바꾼다. (= tt <제목> + tc <색>, 생략한 쪽은 목록에서 선택)
    param(
        [Parameter(Position = 0)]
        [string]$Title,

        [Parameter(Position = 1)]
        [string]$Color
    )

    # 생략한 쪽은 tt/tc처럼 목록에서 고른다. 제목 선택이 취소·실패하면($true가 아니면) 색은 건드리지 않는다.
    $titleArgs = @{}
    if ($PSBoundParameters.ContainsKey('Title')) { $titleArgs.Title = $Title }

    if (-not (@(set-tabtitle @titleArgs) -contains $true)) { return }
    $null = set-tabcolor -Color $Color
}

Register-ArgumentCompleter -CommandName tc, tb, set-tabcolor -ParameterName Color -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    Get-TabColorPalette | Where-Object { $_.Id -like "$wordToComplete*" } | ForEach-Object {
        $hexText = if ($_.Hex) { $_.Hex } else { '색 없음' }
        [System.Management.Automation.CompletionResult]::new($_.Id, $_.Id, 'ParameterValue', ("{0} {1}" -f $_.Name, $hexText))
    }
}

# 제목 후보(SV 별칭, SV+경로, 현재 폴더)를 Tab으로 채운다.
Register-ArgumentCompleter -CommandName tb, set-tabtitle -ParameterName Title -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $word = $wordToComplete.Trim("'`"")
    $candidates = @(
        if (-not [string]::IsNullOrWhiteSpace($global:SV)) {
            [string]$global:SV
            if (-not [string]::IsNullOrWhiteSpace($global:SVDIR)) { "{0}:{1}" -f $global:SV, $global:SVDIR }
        }
        Split-Path -Leaf $PWD.ProviderPath
    ) | Where-Object { $_ -and $_ -like "$word*" } | Select-Object -Unique

    foreach ($candidate in $candidates) {
        $text = if ($candidate -match '[\s''"$;,(){}#]') { "'{0}'" -f ($candidate -replace "'", "''") } else { $candidate }
        [System.Management.Automation.CompletionResult]::new($text, $candidate, 'ParameterValue', $candidate)
    }
}

#########################################################
# 터미널 탭 제목 / 색상 (tt/tc/tb) 영역 End
#########################################################


#########################################################
# 터미널 작업공간 스냅샷 (ws) 영역 Start
#########################################################
# 창에 열린 탭 순서 · 분할 구조 · 각 pane의 선택 상태(SV/DST/SVDIR/작업 경로)를 파일로 저장하고 그대로 다시 연다.
#
# 화면 구조는 UI 자동화로 읽는다 - WT가 구조를 알려주는 공개 방법이 없기 때문이다.
# 각 pane의 변수는 밖에서 읽을 수 없으므로(pane마다 프로세스가 따로다) pane에 걸어둔 감시기가 요청을 받으면 스스로 답한다.
# 감시기는 셸이 놀고 있을 때만 돌 수 있어, 명령을 실행 중인 pane은 응답하지 못한다 (저장할 때 어느 pane인지 알려준다).
# 요청/응답 파일은 임시 폴더에서만 오가고 저장이 끝나면 지운다 - 남는 것은 스냅샷 파일 하나뿐이다.

$global:ws_req_dir = Join-Path ([IO.Path]::GetTempPath()) 'pws-ws'
$global:ws_store_dir = Join-Path (Split-Path -Parent $PROFILE.CurrentUserCurrentHost) 'workspaces'

function Invoke-WsPaneRequest {
    # fnc-ignore
    # 스냅샷 요청 파일 하나를 처리한다. (각 pane의 감시기가 유휴 상태에서 부른다)
    param([string]$Path)

    $name = [IO.Path]::GetFileName($Path)

    if ($name -like 'wsrel-*') {
        # 표식으로 바꿔 둔 제목을 되돌린다. 빈 값이면 WT가 프로필 이름으로 돌아간다.
        Write-TabTitleSequence ([string]$env:OMP_TITLE)
        return
    }

    if ($name -notlike 'wsreq-*') { return }

    # 화면의 어느 자리가 이 pane인지 정확히 맞추려고 제목을 잠깐 표식으로 바꾼다 (wsrel- 요청에서 되돌린다).
    $marker = "ws:{0}" -f $PID
    Write-TabTitleSequence $marker

    $state = [ordered]@{
        Pid      = $PID
        Marker   = $marker
        Session  = [string]$env:WT_SESSION
        Title    = [string]$env:OMP_TITLE
        TitleAuto = [string]$env:OMP_TITLE_AUTO
        TabColor = [string]$env:OMP_TABCOLOR
        Cwd      = if ($PWD.Provider.Name -eq 'FileSystem') { $PWD.ProviderPath } else { $HOME }
        Cols     = 0
        Rows     = 0
        Last     = ''
    }

    # 창 크기를 글자 수(cols,rows)로 되살리려면 셀 하나의 크기를 알아야 한다.
    # pane의 화면 사각형을 이 값으로 나누면 셀 크기가 나온다.
    try {
        $state.Cols = [Console]::WindowWidth
        $state.Rows = [Console]::WindowHeight
    }
    catch { }

    $last = Get-History -Count 1 -ErrorAction SilentlyContinue
    if ($last) { $state.Last = [string]$last.CommandLine }

    foreach ($nm in 'SV', 'SVID', 'SVIP', 'SVPORT', 'SVDIR', 'DST', 'DSTID', 'DSTIP', 'DSTPORT') {
        $var = Get-Variable $nm -Scope Global -ErrorAction SilentlyContinue
        $state[$nm] = if ($var -and $null -ne $var.Value) { [string]$var.Value } else { '' }
    }

    $reply = Join-Path $global:ws_req_dir ("reply-{0}-{1}.json" -f $name.Substring(6), $PID)
    $state | ConvertTo-Json -Compress | Set-Content -LiteralPath $reply -Encoding utf8
}

function Register-WsPaneAgent {
    # fnc-ignore
    # 이 pane이 스냅샷 요청에 답할 수 있게 감시기를 건다. (프로필 로드 때 1회, 약 8ms)
    if ($global:ws_agent) { return }
    if (-not $env:WT_SESSION) { return }

    try {
        if (-not [IO.Directory]::Exists($global:ws_req_dir)) {
            $null = [IO.Directory]::CreateDirectory($global:ws_req_dir)
        }

        $watcher = [IO.FileSystemWatcher]::new($global:ws_req_dir, 'ws*')
        $watcher.EnableRaisingEvents = $true

        $null = Register-ObjectEvent -InputObject $watcher -EventName Created -SourceIdentifier ("ws-agent-" + $PID) -Action {
            try { Invoke-WsPaneRequest -Path $Event.SourceEventArgs.FullPath } catch { }
        }

        $global:ws_agent = $watcher
    }
    catch {
        Write-Warning ("작업공간 감시기를 걸지 못했습니다: {0}" -f $_.Exception.Message)
    }
}

function Get-WsTerminalLayout {
    # fnc-ignore
    # UI 자동화로 내 창의 탭 순서와 각 탭의 pane(사각형 + 표식)을 읽는다. (시험 때 이 함수만 바꿔 끼운다)
    #
    # pane 자체의 UIA 이름은 셸이 보낸 제목을 따라가지 않는다(프로필 이름 그대로다). 대신 탭 이름이
    # '지금 활성화된 pane의 제목'을 보여주므로, pane을 하나씩 활성화하며 탭 이름(그 pane이 붙인 표식)과
    # 포커스된 pane의 사각형을 짝지어 읽는다. 비활성 탭은 내용이 만들어져 있지 않아 탭도 하나씩 활성화한다.
    #
    # RequestPath를 주면 pane을 읽기 직전에 요청 파일을 다시 만들어 표식을 새로 달게 한다.
    # (프롬프트가 한 번 더 그려지면 제목이 원래대로 돌아가 표식이 사라지기 때문이다)
    #
    # ActiveOnly면 지금 보고 있는 탭만 읽는다(dup -t). 다른 탭을 건드리지 않고 창 크기도 읽지 않는다.
    # SettleMs를 주면 요청은 여기서 처음 보낸다 - pane이 하나뿐이면 요청 자체를 보내지 않고,
    # 여럿이면 보낸 뒤 그 시간 동안은 표식이 달린 pane만 받아들인다(표식을 달기 전 제목을 그 pane 것으로 잘못 적지 않게).
    param([string]$SelfMarker, [string]$RequestPath, [switch]$ActiveOnly, [int]$SettleMs = 0)

    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes

    $termCond = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'TermControl')
    $windowCond = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'CASCADIA_HOSTING_WINDOW_CLASS')
    $itemCond = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'ListViewItem')

    $selection = [System.Windows.Automation.SelectionItemPattern]::Pattern
    $descendants = [System.Windows.Automation.TreeScope]::Descendants

    # 창이 여러 개여도 프로세스는 하나라서 MainWindowHandle로는 못 고른다. 내 표식이 탭 이름에 보이는 창이 내 창이다.
    $root = $null
    $items = @()

    foreach ($candidate in @([System.Windows.Automation.AutomationElement]::RootElement.FindAll(
                [System.Windows.Automation.TreeScope]::Children, $windowCond))) {

        $tabs = @($candidate.FindAll($descendants, $itemCond))

        foreach ($tab in $tabs) {
            if ($tab.Current.Name -eq $SelfMarker) { $root = $candidate; $items = $tabs; break }
        }

        if ($root) { break }
    }

    if (-not $root -or $items.Count -eq 0) { return $null }

    $activeIndex = 0
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].GetCurrentPattern($selection).Current.IsSelected) { $activeIndex = $i }
    }

    $canFocus = [bool](Get-Command wt -ErrorAction SilentlyContinue)
    $tabsOut = @()
    $selfTab = $activeIndex
    $selfPaneId = 0
    $readyAt = $null

    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($ActiveOnly -and $i -ne $activeIndex) { continue }

        $pattern = $items[$i].GetCurrentPattern($selection)

        if (-not $pattern.Current.IsSelected) {
            $pattern.Select()
            Start-Sleep -Milliseconds 250
        }

        $terms = @($root.FindAll($descendants, $termCond) | Where-Object {
                $_.Current.BoundingRectangle.Width -gt 1 -and $_.Current.BoundingRectangle.Height -gt 1
            })

        $panes = @()

        if ($terms.Count -eq 1) {
            $rect = $terms[0].Current.BoundingRectangle
            $panes += [pscustomobject]@{
                Name = [string]$items[$i].Current.Name
                X    = [double]$rect.X; Y = [double]$rect.Y
                W    = [double]$rect.Width; H = [double]$rect.Height
            }
        }
        else {
            # pane을 하나씩 활성화하면 탭 이름이 그 pane의 제목(표식)으로 바뀐다.
            # wt 실행이 늦어 아직 포커스가 안 옮겨졌을 수 있으므로, '새 사각형 + 새 표식'이 확인될 때까지 기다린 뒤 기록한다.
            # (기다리지 않으면 직전 pane의 정보를 그대로 다시 읽어 여러 pane이 같은 상태로 저장된다)
            $mapped = @{}
            $usedMarks = @{}
            $idByKey = @{}
            $originKey = ''

            $current = @($terms | Where-Object { $_.Current.HasKeyboardFocus })
            if ($current.Count -eq 1) {
                $rect = $current[0].Current.BoundingRectangle
                $originKey = "{0:0},{1:0}" -f $rect.X, $rect.Y
            }

            if ($SettleMs -gt 0 -and -not $readyAt) {
                Update-WsRequest -Path $RequestPath
                $readyAt = (Get-Date).AddMilliseconds($SettleMs)
            }

            # pane 번호는 만든 순서대로 붙고 중간에 빠질 수 있어, 필요한 만큼 번호를 넓혀가며 찾는다.
            $paneId = 0
            $guard = 0

            while ($panes.Count -lt $terms.Count -and $guard -lt (($terms.Count * 3) + 6)) {
                $guard++
                $target = $paneId
                $paneId++

                if ($canFocus) { & wt -w 0 focus-pane -t $target 2>$null }

                # 표식을 다시 달게 한다 (이 pane이 그 사이 제목을 원래대로 되돌렸을 수 있다).
                Update-WsRequest -Path $RequestPath

                $deadline = (Get-Date).AddMilliseconds(2500)
                $retry = 0

                while ((Get-Date) -lt $deadline) {
                    Start-Sleep -Milliseconds 120
                    $retry++

                    # 중간에 한 번 더 요청해 둔다 (느린 PC에서 첫 요청이 늦게 처리되는 경우).
                    if ($retry -eq 6) { Update-WsRequest -Path $RequestPath }

                    $focused = @($terms | Where-Object { $_.Current.HasKeyboardFocus })
                    if ($focused.Count -ne 1) { continue }

                    $rect = $focused[0].Current.BoundingRectangle
                    $key = "{0:0},{1:0}" -f $rect.X, $rect.Y
                    if ($mapped.ContainsKey($key)) { continue }

                    # 탭 제목이 아직 이전 pane의 표식이면 바뀔 때까지 더 기다린다.
                    $name = [string]$items[$i].Current.Name
                    if ($name -like 'ws:*' -and $usedMarks.ContainsKey($name)) { continue }
                    if ($readyAt -and $name -notlike 'ws:*' -and (Get-Date) -lt $readyAt) { continue }

                    $mapped[$key] = $true
                    $idByKey[$key] = $target
                    if ($name -like 'ws:*') { $usedMarks[$name] = $true }

                    $panes += [pscustomobject]@{
                        Name = $name
                        X    = [double]$rect.X; Y = [double]$rect.Y
                        W    = [double]$rect.Width; H = [double]$rect.Height
                    }

                    if ($name -eq $SelfMarker) { $selfTab = $i; $selfPaneId = $target }
                    break
                }

                if (-not $canFocus) { break }
            }

            # 끝내 확인하지 못한 pane은 자리만 남긴다 (상태는 '응답 없음'으로 처리된다).
            foreach ($term in $terms) {
                $rect = $term.Current.BoundingRectangle
                $key = "{0:0},{1:0}" -f $rect.X, $rect.Y
                if ($mapped.ContainsKey($key)) { continue }

                $mapped[$key] = $true
                $panes += [pscustomobject]@{
                    Name = ''
                    X    = [double]$rect.X; Y = [double]$rect.Y
                    W    = [double]$rect.Width; H = [double]$rect.Height
                }
            }

            # 이 탭에서 원래 보고 있던 pane으로 되돌린다.
            if ($canFocus -and $originKey -and $idByKey.ContainsKey($originKey)) {
                & wt -w 0 focus-pane -t $idByKey[$originKey] 2>$null
            }
        }

        $tabsOut += [pscustomobject]@{ Index = $i; Title = [string]$items[$i].Current.Name; Panes = $panes }
    }

    # 지금 탭만 읽었으면 탭을 옮겨 다니지 않았으므로 되돌릴 것이 없다 (pane 포커스는 위에서 되돌렸다).
    if ($ActiveOnly) {
        return [pscustomobject]@{ ActiveIndex = $activeIndex; Tabs = $tabsOut; Window = $null }
    }

    # 보고 있던 탭과 pane으로 되돌린다.
    $items[$selfTab].GetCurrentPattern($selection).Select()
    if ($canFocus) {
        Start-Sleep -Milliseconds 150
        & wt -w 0 focus-pane -t $selfPaneId 2>$null
    }

    # 창 위치·크기는 Win32 기준으로 읽는다 (--pos가 쓰는 기준과 같아야 복원 위치가 맞는다).
    $windowRect = $null
    $handle = $root.Current.NativeWindowHandle

    if ($handle) { $windowRect = Get-WsWindowRect -Handle $handle }

    if (-not $windowRect) {
        $fallback = $root.Current.BoundingRectangle
        $windowRect = [pscustomobject]@{
            X = [int]$fallback.X; Y = [int]$fallback.Y
            W = [int]$fallback.Width; H = [int]$fallback.Height
        }
    }

    [pscustomobject]@{
        ActiveIndex = $activeIndex
        Tabs        = $tabsOut
        Window      = $windowRect
    }
}

function Initialize-WsWin32 {
    # fnc-ignore
    # 창 위치·크기를 읽고 맞추는 데 쓰는 Win32 함수를 한 번만 준비한다.
    if (-not ('WsNative.Win32' -as [type])) {
        Add-Type -Namespace WsNative -Name Win32 -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

[DllImport("user32.dll")]
[return: MarshalAs(UnmanagedType.Bool)]
public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

[DllImport("user32.dll")]
[return: MarshalAs(UnmanagedType.Bool)]
public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

[DllImport("user32.dll")]
[return: MarshalAs(UnmanagedType.Bool)]
public static extern bool ShowWindow(IntPtr hWnd, int cmd);
'@
    }
}

function Get-WsWindowRect {
    # fnc-ignore
    # 창의 위치·크기를 Win32 기준으로 읽는다. (UI 자동화 사각형은 그림자만큼 어긋나 복원 기준으로 못 쓴다)
    param([int]$Handle)

    Initialize-WsWin32

    # 복원할 때 SetWindowPos로 그대로 맞출 것이므로 같은 기준(GetWindowRect)으로 읽는다.
    $rect = New-Object WsNative.Win32+RECT

    if (-not [WsNative.Win32]::GetWindowRect([IntPtr]$Handle, [ref]$rect)) { return $null }

    [pscustomobject]@{
        X = $rect.Left
        Y = $rect.Top
        W = ($rect.Right - $rect.Left)
        H = ($rect.Bottom - $rect.Top)
    }
}

function Update-WsRequest {
    # fnc-ignore
    # 요청 파일을 다시 만들어 각 pane이 표식(제목)을 새로 달게 한다. (같은 이름으로 다시 만들어야 감시기가 반응한다)
    param([string]$Path)

    if (-not $Path) { return }

    try {
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        Set-Content -LiteralPath $Path -Value 'again' -Encoding utf8
    }
    catch { }
}

function Set-WsPaneState {
    # fnc-ignore
    # pane 하나에 그 pane이 보내온 상태를 붙인다.
    param([object]$Leaf, [object]$State)

    Add-Member -InputObject $Leaf -NotePropertyName Responded -NotePropertyValue $true -Force

    foreach ($nm in 'Pid', 'Title', 'TitleAuto', 'TabColor', 'Cwd', 'Last', 'Cols', 'Rows', 'SV', 'SVID', 'SVIP', 'SVPORT', 'SVDIR', 'DST', 'DSTID', 'DSTIP', 'DSTPORT') {
        Add-Member -InputObject $Leaf -NotePropertyName $nm -NotePropertyValue ([string]$State.$nm) -Force
    }
}

function Get-WsTerminalWindowHandles {
    # fnc-ignore
    # 지금 떠 있는 Windows Terminal 창들의 핸들을 모은다. (복원 직후 새로 생긴 창을 찾는 데 쓴다)
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes

    $cond = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'CASCADIA_HOSTING_WINDOW_CLASS')

    @([System.Windows.Automation.AutomationElement]::RootElement.FindAll(
            [System.Windows.Automation.TreeScope]::Children, $cond) |
        ForEach-Object { [int]$_.Current.NativeWindowHandle } | Where-Object { $_ })
}

function Set-WsWindowPlacement {
    # fnc-ignore
    # 복원한 창을 저장해 둔 픽셀 크기·위치에 정확히 맞춘다.
    # (wt --size는 글자 수 단위라 분할 구분선·여백 때문에 저장/복원을 되풀이하면 창이 조금씩 줄어든다)
    param([int]$Handle, [object]$Window)

    Initialize-WsWin32

    if ($Window.Maximized) {
        # 3 = SW_MAXIMIZE
        [void][WsNative.Win32]::ShowWindow([IntPtr]$Handle, 3)
        return
    }

    $width = [int]$Window.W
    $height = [int]$Window.H
    if ($width -le 0 -or $height -le 0) { return }

    # 0x0004 SWP_NOZORDER | 0x0010 SWP_NOACTIVATE
    [void][WsNative.Win32]::SetWindowPos([IntPtr]$Handle, [IntPtr]::Zero, [int]$Window.X, [int]$Window.Y, $width, $height, 0x0014)
}

function Test-WsMaximized {
    # fnc-ignore
    # 창이 모니터 작업 영역을 거의 꽉 채우면 최대화 상태로 본다. (복원할 때 --maximized로 연다)
    param([object]$Rect)

    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing

        $center = [System.Drawing.Point]::new([int]($Rect.X + ($Rect.W / 2)), [int]($Rect.Y + ($Rect.H / 2)))
        $area = [System.Windows.Forms.Screen]::FromPoint($center).WorkingArea

        return (($Rect.W -ge ($area.Width - 24)) -and ($Rect.H -ge ($area.Height - 24)))
    }
    catch { return $false }
}

function ConvertTo-WsPaneTree {
    # fnc-ignore
    # pane 사각형 목록을 좌우(V)/상하(H) 분할 트리로 바꾼다. 복원할 때 분할 방향과 비율로 쓴다.
    param([object[]]$Panes)

    $list = @($Panes)
    if ($list.Count -eq 0) { return $null }
    if ($list.Count -eq 1) { return [pscustomobject]@{ Kind = 'pane'; Pane = $list[0] } }

    # 같은 방향으로 죽 늘어선 경계선을 하나 찾는다. 모든 pane이 그 선의 왼쪽/오른쪽(또는 위/아래)으로 깔끔히 갈려야 한다.
    foreach ($dir in 'V', 'H') {
        $edges = @($list | ForEach-Object { if ($dir -eq 'V') { $_.X + $_.W } else { $_.Y + $_.H } } | Sort-Object -Unique)

        foreach ($edge in $edges) {
            $first = @($list | Where-Object { if ($dir -eq 'V') { ($_.X + $_.W) -le ($edge + 2) } else { ($_.Y + $_.H) -le ($edge + 2) } })
            $second = @($list | Where-Object { if ($dir -eq 'V') { $_.X -ge ($edge - 2) } else { $_.Y -ge ($edge - 2) } })

            if ($first.Count -eq 0 -or $second.Count -eq 0) { continue }
            if (($first.Count + $second.Count) -ne $list.Count) { continue }

            $start = ($list | ForEach-Object { if ($dir -eq 'V') { $_.X } else { $_.Y } } | Measure-Object -Minimum).Minimum
            $end = ($list | ForEach-Object { if ($dir -eq 'V') { $_.X + $_.W } else { $_.Y + $_.H } } | Measure-Object -Maximum).Maximum
            $mid = ($second | ForEach-Object { if ($dir -eq 'V') { $_.X } else { $_.Y } } | Measure-Object -Minimum).Minimum

            $total = $end - $start
            if ($total -le 0) { continue }

            # 분할 비율은 '새로 만드는 pane(뒤쪽)'의 몫이다 - wt split-pane -s 가 그 기준이다.
            $ratio = [Math]::Round((($end - $mid) / $total), 3)
            if ($ratio -le 0.02 -or $ratio -ge 0.98) { continue }

            return [pscustomobject]@{
                Kind   = 'split'
                Dir    = $dir
                Ratio  = $ratio
                First  = (ConvertTo-WsPaneTree -Panes $first)
                Second = (ConvertTo-WsPaneTree -Panes $second)
            }
        }
    }

    # 나눌 선을 못 찾으면(겹쳐 보이는 경우) 순서대로 나열만 해 둔다 - 복원은 좌우 균등 분할로 한다.
    $half = [int][Math]::Ceiling($list.Count / 2)

    [pscustomobject]@{
        Kind   = 'split'
        Dir    = 'V'
        Ratio  = 0.5
        First  = (ConvertTo-WsPaneTree -Panes $list[0..($half - 1)])
        Second = (ConvertTo-WsPaneTree -Panes $list[$half..($list.Count - 1)])
    }
}

function Get-WsTreeCells {
    # fnc-ignore
    # 분할 트리 전체가 몇 글자인지 센다. 좌우 분할이면 가로를 더하고 구분선 한 칸을 넣는다.
    # (픽셀로 환산하면 반올림 때문에 한 칸씩 어긋나므로, 각 pane이 보고한 글자 수로 직접 센다)
    param([object]$Node)

    if (-not $Node) { return $null }

    if ($Node.Kind -eq 'pane') {
        $cols = [int]$Node.Pane.Cols
        $rows = [int]$Node.Pane.Rows

        if ($cols -le 0 -or $rows -le 0) { return $null }
        return [pscustomobject]@{ Cols = $cols; Rows = $rows }
    }

    $first = Get-WsTreeCells -Node $Node.First
    $second = Get-WsTreeCells -Node $Node.Second

    if (-not $first -or -not $second) { return $null }

    if ($Node.Dir -eq 'V') {
        return [pscustomobject]@{ Cols = ($first.Cols + $second.Cols + 1); Rows = [Math]::Max($first.Rows, $second.Rows) }
    }

    [pscustomobject]@{ Cols = [Math]::Max($first.Cols, $second.Cols); Rows = ($first.Rows + $second.Rows + 1) }
}

function Get-WsLeafPanes {
    # fnc-ignore
    # 분할 트리 안의 pane을 생성 순서대로 모은다.
    param([object]$Node)

    if (-not $Node) { return @() }
    if ($Node.Kind -eq 'pane') { return @($Node.Pane) }

    @(Get-WsLeafPanes -Node $Node.First) + @(Get-WsLeafPanes -Node $Node.Second)
}

function Get-WsPaneSpot {
    # fnc-ignore
    # 탭 안에서 이 pane이 어느 자리인지 사람 말로 적는다. (응답하지 않은 pane을 알려줄 때 쓴다)
    param([object]$Pane, [object[]]$All)

    $minX = ($All | ForEach-Object { $_.X } | Measure-Object -Minimum).Minimum
    $maxX = ($All | ForEach-Object { $_.X + $_.W } | Measure-Object -Maximum).Maximum
    $minY = ($All | ForEach-Object { $_.Y } | Measure-Object -Minimum).Minimum
    $maxY = ($All | ForEach-Object { $_.Y + $_.H } | Measure-Object -Maximum).Maximum

    $cx = $Pane.X + ($Pane.W / 2)
    $cy = $Pane.Y + ($Pane.H / 2)

    $side = if (($maxX - $minX) -le ($Pane.W + 4)) { '' }
        elseif ($cx -lt (($minX + $maxX) / 2)) { '왼쪽' } else { '오른쪽' }

    $level = if (($maxY - $minY) -le ($Pane.H + 4)) { '' }
        elseif ($cy -lt (($minY + $maxY) / 2)) { '위' } else { '아래' }

    $spot = (@($side, $level) | Where-Object { $_ }) -join ' '
    if ($spot) { $spot } else { '전체' }
}

function Save-WsSnapshot {
    # fnc-ignore
    # 현재 창의 탭/분할/각 pane 상태를 읽어 스냅샷 파일로 저장한다. (ws save)
    param([string]$Name, [string]$Memo, [switch]$Force, [switch]$Yes)

    if (-not $env:WT_SESSION) {
        Write-Host "Windows Terminal 안에서만 저장할 수 있습니다." -ForegroundColor Yellow
        return
    }

    if ($Name -match '[\\/:*?"<>|]') {
        Write-Error ("이름에 쓸 수 없는 문자가 있습니다: {0}" -f $Name)
        return
    }

    if (-not [IO.Directory]::Exists($global:ws_store_dir)) {
        $null = [IO.Directory]::CreateDirectory($global:ws_store_dir)
    }

    $file = Join-Path $global:ws_store_dir ("{0}.json" -f $Name)

    if ((Test-Path -LiteralPath $file) -and -not $Yes) {
        Write-Host ("[{0}] 스냅샷이 이미 있습니다. 덮어쓸까요? " -f $Name) -ForegroundColor Yellow -NoNewline
        if ((Read-Host "(y/N)") -notmatch '^(y|yes)$') {
            Write-Host "취소했습니다." -ForegroundColor DarkGray
            return
        }
    }

    if (-not [IO.Directory]::Exists($global:ws_req_dir)) {
        $null = [IO.Directory]::CreateDirectory($global:ws_req_dir)
    }

    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $selfMarker = "ws:{0}" -f $PID
    $requestPath = Join-Path $global:ws_req_dir ("wsreq-{0}" -f $id)
    $releasePath = Join-Path $global:ws_req_dir ("wsrel-{0}" -f $id)

    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    Write-Host ("{0}save:$esc[0m {1}{2}$esc[0m  {0}(pane 상태 요청 중...)$esc[0m" -f $sub, $head, $Name)

    # 이 pane도 화면에서 찾아야 하므로 같은 표식을 직접 단다 (실행 중이라 감시기는 못 돈다).
    Write-TabTitleSequence $selfMarker
    Set-Content -LiteralPath $requestPath -Value $id -Encoding utf8

    # 유휴 pane은 0.3초 안에 답한다. 느린 PC를 감안해 1.5초 기다린 뒤 화면을 읽는다.
    Start-Sleep -Milliseconds 1500

    $layout = $null

    try { $layout = Get-WsTerminalLayout -SelfMarker $selfMarker -RequestPath $requestPath }
    catch { Write-Error ("화면 구조를 읽지 못했습니다: {0}" -f $_.Exception.Message) }

    # 화면을 읽는 동안(pane마다 요청을 다시 보낸다) 늦게 도착한 응답까지 함께 모은다.
    $states = @{}
    $replies = @(Get-ChildItem -LiteralPath $global:ws_req_dir -Filter ("reply-{0}-*.json" -f $id) -ErrorAction SilentlyContinue)

    foreach ($reply in $replies) {
        try {
            $state = Get-Content -LiteralPath $reply.FullName -Raw -Encoding utf8 | ConvertFrom-Json
            $states[$state.Marker] = $state
        }
        catch { }
    }

    # 표식을 되돌린다 (다른 pane은 감시기가, 이 pane은 직접).
    Set-Content -LiteralPath $releasePath -Value $id -Encoding utf8
    Start-Sleep -Milliseconds 400
    Write-TabTitleSequence ([string]$env:OMP_TITLE)

    Remove-Item -LiteralPath $requestPath, $releasePath -Force -ErrorAction SilentlyContinue
    $replies | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }

    if (-not $layout) {
        Write-Error "내 창을 찾지 못했습니다. (Windows Terminal 창에서 실행해 주세요)"
        return
    }

    $tabs = @()
    $missing = @()
    $usedStates = @{}
    $paneCount = 0
    $cellW = 0.0
    $cellH = 0.0
    $contentW = 0.0
    $contentH = 0.0

    foreach ($tab in $layout.Tabs) {
        # 저장을 실행 중인 이 pane은 스냅샷에서 뺀다 (복원할 때 다시 만들 이유가 없다).
        $panes = @($tab.Panes | Where-Object { $_.Name -ne $selfMarker })
        if ($panes.Count -eq 0) { continue }

        # 탭 내용 영역(= 터미널 영역)은 모든 탭이 같다. 창 크기를 글자 수로 환산할 때 쓴다.
        if ($contentW -le 0) {
            $contentW = (($tab.Panes | ForEach-Object { $_.X + $_.W } | Measure-Object -Maximum).Maximum -
                ($tab.Panes | ForEach-Object { $_.X } | Measure-Object -Minimum).Minimum)
            $contentH = (($tab.Panes | ForEach-Object { $_.Y + $_.H } | Measure-Object -Maximum).Maximum -
                ($tab.Panes | ForEach-Object { $_.Y } | Measure-Object -Minimum).Minimum)
        }

        $tree = ConvertTo-WsPaneTree -Panes $panes
        $leaves = @(Get-WsLeafPanes -Node $tree)
        $title = ''
        $color = ''

        foreach ($leaf in $leaves) {
            $paneCount++

            # 한 pane의 응답이 두 자리에 들어가지 않게, 이미 쓴 응답은 다시 쓰지 않는다.
            $state = $null

            if ($leaf.Name -and $states.ContainsKey($leaf.Name) -and -not $usedStates.ContainsKey($leaf.Name)) {
                $state = $states[$leaf.Name]
                $usedStates[$leaf.Name] = $true
            }

            # 셀 하나의 크기(px)는 pane 사각형 ÷ 그 pane의 글자 수로 구한다. 창 크기 복원에 쓴다.
            if ($state -and $cellW -le 0 -and [int]$state.Cols -gt 0 -and [int]$state.Rows -gt 0) {
                $cellW = $leaf.W / [int]$state.Cols
                $cellH = $leaf.H / [int]$state.Rows
            }

            if ($state) {
                Set-WsPaneState -Leaf $leaf -State $state
                if (-not $title -and $state.Title) { $title = [string]$state.Title }
                if (-not $color -and $state.TabColor) { $color = [string]$state.TabColor }
            }
            else {
                Add-Member -InputObject $leaf -NotePropertyName Responded -NotePropertyValue $false -Force
                Add-Member -InputObject $leaf -NotePropertyName Title -NotePropertyValue $leaf.Name -Force
                Add-Member -InputObject $leaf -NotePropertyName Cwd -NotePropertyValue '' -Force
                $missing += [pscustomobject]@{ Tab = $tab.Index; TabTitle = $tab.Title; Spot = (Get-WsPaneSpot -Pane $leaf -All $panes); Name = $leaf.Name; Leaf = $leaf }
            }
        }

        if (-not $title) { $title = [string]$tab.Title }

        $tabs += [pscustomobject]@{
            Title  = $title
            Color  = $color
            Layout = $tree
        }
    }

    if ($tabs.Count -eq 0) {
        Write-Host "저장할 탭이 없습니다. (이 pane 말고 다른 탭/pane이 있어야 합니다)" -ForegroundColor Yellow
        return
    }

    # 자리를 못 찾은 pane과 쓰이지 않은 응답이 하나씩만 남았다면 둘은 같은 pane이다 (표식을 제때 못 읽은 경우).
    $leftover = @($states.Keys | Where-Object { $_ -ne $selfMarker -and -not $usedStates.ContainsKey($_) })

    if ($leftover.Count -eq 1 -and $missing.Count -eq 1) {
        Set-WsPaneState -Leaf $missing[0].Leaf -State $states[$leftover[0]]
        $usedStates[$leftover[0]] = $true
        $missing = @()
    }

    if ($missing.Count -gt 0) {
        # 상태를 보내왔는데도 쓰이지 못한 응답 = 화면에서 그 pane의 자리를 찾지 못한 경우.
        $orphans = @($states.Keys | Where-Object { $_ -ne $selfMarker -and -not $usedStates.ContainsKey($_) })

        Write-Host ""
        Write-Host ("상태를 담지 못한 pane {0}개" -f $missing.Count) -ForegroundColor Yellow

        foreach ($item in $missing) {
            Write-Host ("  탭[{0}] '{1}' 의 {2} pane   (제목: {3})" -f $item.Tab, $item.TabTitle, $item.Spot, $item.Name) -ForegroundColor Yellow
        }

        if ($orphans.Count -gt 0) {
            Write-Host ("  그중 {0}개는 상태를 보내왔지만 화면에서 자리를 찾지 못했습니다 - 쉬고 있는 pane인데 경고가 뜬다면 이 경우입니다." -f $orphans.Count) -ForegroundColor Yellow
            Write-Host "  pane을 찾을 때 제목을 잠깐 표식으로 바꿔 쓰므로, Windows Terminal 설정에 suppressApplicationTitle: false 가 있어야 합니다." -ForegroundColor DarkCyan
            Write-Host "  탭 이름을 마우스로 직접 지정했거나 --title로 연 탭도 제목이 고정돼 찾지 못합니다 (탭 이름 재설정으로 풀립니다)." -ForegroundColor DarkCyan
        }
        else {
            Write-Host "  1) 프로필이 바뀌기 전에 연 pane입니다 - 감시기는 프로필을 읽을 때 걸리므로, 그 pane에서 . `$PROFILE 을 한 번 실행하거나 새로 열어야 합니다." -ForegroundColor DarkCyan
            Write-Host "     (reload는 프롬프트만 새로고침하고 프로필을 다시 읽지 않습니다)" -ForegroundColor DarkCyan
            Write-Host "  2) 명령을 실행 중인 pane입니다 - Ctrl+C로 잠깐 멈춘 뒤 다시 저장하면 변수까지 저장됩니다." -ForegroundColor DarkCyan
            Write-Host "     ssh로 원격 셸에 들어가 있는 pane은 Ctrl+C로 빠져나오지 못하니 먼저 exit 해 주세요." -ForegroundColor DarkCyan
        }

        Write-Host "  구조만 저장하려면: ws save <이름> -f" -ForegroundColor DarkCyan

        if (-not $Force) {
            Write-Host "저장하지 않았습니다." -ForegroundColor Yellow
            return
        }
    }

    # 창 크기·위치도 함께 남긴다. 크기는 글자 수(cols,rows)로 바꿔 둬야 복원할 때 wt가 그대로 연다.
    $window = $null

    if ($layout.Window) {
        # 글자 수는 각 pane이 보고한 값을 트리대로 더해 정확히 센다. 못 세면(응답 없는 pane) 픽셀로 어림한다.
        $cols = 0
        $rows = 0

        foreach ($saved in $tabs) {
            $cells = Get-WsTreeCells -Node $saved.Layout
            if (-not $cells) { continue }
            if ($cells.Cols -gt $cols) { $cols = [int]$cells.Cols }
            if ($cells.Rows -gt $rows) { $rows = [int]$cells.Rows }
        }

        if ($cols -le 0 -and $cellW -gt 0 -and $contentW -gt 0) { $cols = [int][Math]::Round($contentW / $cellW) }
        if ($rows -le 0 -and $cellH -gt 0 -and $contentH -gt 0) { $rows = [int][Math]::Round($contentH / $cellH) }

        $window = [pscustomobject]@{
            X         = [int][Math]::Round($layout.Window.X)
            Y         = [int][Math]::Round($layout.Window.Y)
            W         = [int][Math]::Round($layout.Window.W)
            H         = [int][Math]::Round($layout.Window.H)
            Cols      = $cols
            Rows      = $rows
            Maximized = [bool](Test-WsMaximized -Rect $layout.Window)
        }
    }

    # 마지막 명령이 c(인자 없는 접속)인 pane은 복원할 때 다시 접속할지 한 번 묻는다. 다른 명령은 다시 실행하지 않는다.
    # (접속 중인 pane은 답하지 못하므로 ssh를 끊고 저장한다 - 그러면 마지막 명령이 c로 남는다)
    # 먼저 전부 할지 묻고, n이면 체크 목록에서 pane을 골라 그대로 저장한다.
    $connectPanes = @(for ($t = 0; $t -lt $tabs.Count; $t++) {
            Get-WsLeafPanes -Node $tabs[$t].Layout | Where-Object { $_.SV -and ([string]$_.Last).Trim() -match '^(c|ssh-con)$' } |
                ForEach-Object { [pscustomobject]@{ Tab = $t + 1; Pane = $_ } }
        })

    if ($connectPanes.Count -gt 0) {
        $labels = @($connectPanes | ForEach-Object { "탭[{0}] {1}  SV={2}" -f $_.Tab, $(if ($_.Pane.Title) { $_.Pane.Title } else { 'pwsh' }), $_.Pane.SV })

        Write-Host ""
        Write-Host ("마지막 명령이 c(접속)인 pane {0}개" -f $connectPanes.Count) -ForegroundColor Cyan
        foreach ($label in $labels) { Write-Host ("  {0}" -f $label) }

        $answer = if ($Yes) { 'y' } else { Read-Host "복원할 때 전부 c로 다시 접속할까요? (Y/n - n이면 골라서)" }
        $chosen = if ($answer -notmatch '^\s*(n|no)\s*$') { @(0..($connectPanes.Count - 1)) }
            else {
                $picked = Select-WsCheckList -Header '복원할 때 c로 다시 접속할 pane' -Rows $labels
                if ($null -eq $picked) { Write-Host "  선택을 취소했습니다 - 자동 접속 없이 저장합니다." -ForegroundColor Yellow; @() } else { @($picked) }
            }

        for ($i = 0; $i -lt $connectPanes.Count; $i++) {
            Add-Member -InputObject $connectPanes[$i].Pane -NotePropertyName AutoConnect -NotePropertyValue ($chosen -contains $i) -Force
        }
        Write-Host ("  자동 접속: {0}개 / {1}개" -f $chosen.Count, $connectPanes.Count) -ForegroundColor DarkCyan
    }

    $snapshot = [pscustomobject]@{
        Version = 1
        Name    = $Name
        Memo    = [string]$Memo
        SavedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Window  = $window
        Tabs    = $tabs
    }

    $snapshot | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $file -Encoding utf8
    Write-Host ("저장 완료: {0}  (탭 {1} / pane {2})" -f $file, $tabs.Count, $paneCount) -ForegroundColor Green
    Show-WsSnapshot -Name $Name
}

function Select-WsCheckList {
    # fnc-ignore
    # 체크박스 목록 (ws save 자동 접속 고르기). ↑↓ 이동, Space 체크, a 전체 선택/해제, Enter 확정 → 고른 번호들, Esc/q → $null.
    param([string]$Header, [string[]]$Rows, [string]$Hint = '↑↓ 이동 | Space 체크 | a 전체 | Enter 확정 | Esc/q 취소')

    $esc = [char]27
    $pos = 0
    $checked = [bool[]]::new($Rows.Count)

    [Console]::Write("$esc[?1049h$esc[?25l")

    try {
        while ($true) {
            $sb = [System.Text.StringBuilder]::new()
            [void]$sb.Append("$esc[H$esc[2J")
            [void]$sb.Append("$esc[93m$Header$esc[0m`n")
            [void]$sb.Append("$esc[38;5;250m  $Hint$esc[0m`n`n")

            for ($i = 0; $i -lt $Rows.Count; $i++) {
                $cursor = if ($i -eq $pos) { "$esc[92m>$esc[0m" } else { ' ' }
                $box = if ($checked[$i]) { "$esc[92m[x]$esc[0m" } else { '[ ]' }
                [void]$sb.Append((" {0} {1} {2}$esc[0m`n" -f $cursor, $box, $Rows[$i]))
            }

            [void]$sb.Append(("`n$esc[38;5;250m  선택 {0} / {1}$esc[0m`n" -f @($checked | Where-Object { $_ }).Count, $Rows.Count))
            [Console]::Write($sb.ToString())

            switch (Read-SshPickerKey) {
                'UpArrow'   { $pos = ($pos - 1 + $Rows.Count) % $Rows.Count }
                'DownArrow' { $pos = ($pos + 1) % $Rows.Count }
                'Spacebar'  { $checked[$pos] = -not $checked[$pos] }
                'A' {
                    $all = $checked -notcontains $false
                    for ($i = 0; $i -lt $checked.Count; $i++) { $checked[$i] = -not $all }
                }
                'Enter'  { return , @(for ($i = 0; $i -lt $checked.Count; $i++) { if ($checked[$i]) { $i } }) }
                'Escape' { return $null }
                'Q'      { return $null }
            }
        }
    }
    finally {
        [Console]::Write("$esc[?1049l$esc[?25h")
    }
}

function Show-WsTree {
    # fnc-ignore
    # 분할 트리를 들여쓰기로 그린다. (ws show)
    param([object]$Node, [int]$Depth = 2)

    $esc = [char]27
    $dim = "$esc[38;5;245m"
    $reset = "$esc[0m"
    $pad = ' ' * ($Depth * 2)

    if ($Node.Kind -eq 'pane') {
        $pane = $Node.Pane
        $bits = @()

        if ($pane.SV) { $bits += "SV={0}" -f $pane.SV }
        if ($pane.SVDIR) { $bits += "DIR={0}" -f $pane.SVDIR }
        if ($pane.DST) { $bits += "DST={0}" -f $pane.DST }
        if ($pane.Cwd) { $bits += $pane.Cwd }
        if (-not $pane.Responded) { $bits += '응답 없음(구조만)' }

        $label = if ($pane.Title) { $pane.Title } else { 'pwsh' }
        Write-Host ("{0}· {1}  {2}{3}{4}" -f $pad, $label, $dim, ($bits -join '  ·  '), $reset)

        if ($pane.Last) {
            Write-Host ("{0}  {1}마지막 명령: {2}{3}" -f $pad, $dim, $pane.Last, $reset)
        }

        if ($pane.AutoConnect -eq $true -and $pane.SV) {
            Write-Host ("{0}  {1}복원 후 자동 접속: c ({2}){3}" -f $pad, $dim, $pane.SV, $reset)
        }

        return
    }

    $dirText = if ($Node.Dir -eq 'V') { '좌우' } else { '상하' }
    Write-Host ("{0}{1}{2} 분할 (뒤쪽 {3}%){4}" -f $pad, $dim, $dirText, [int]($Node.Ratio * 100), $reset)
    Show-WsTree -Node $Node.First -Depth ($Depth + 1)
    Show-WsTree -Node $Node.Second -Depth ($Depth + 1)
}

function Show-WsSnapshot {
    # fnc-ignore
    # 스냅샷 하나를 나무 모양으로 보여준다. (ws show)
    param([string]$Name)

    $file = Join-Path $global:ws_store_dir ("{0}.json" -f $Name)

    if (-not (Test-Path -LiteralPath $file)) {
        Write-Error ("스냅샷을 찾지 못했습니다: {0}" -f $Name)
        return
    }

    $snapshot = Get-Content -LiteralPath $file -Raw -Encoding utf8 | ConvertFrom-Json
    $esc = [char]27
    $head = "$esc[1;38;2;231;111;81m"
    $sub = "$esc[38;5;245m"

    $panes = 0
    foreach ($tab in $snapshot.Tabs) { $panes += @(Get-WsLeafPanes -Node $tab.Layout).Count }

    Write-Host ("{0}workspace:$esc[0m {1}{2}$esc[0m  {0}(탭 {3} · pane {4} · {5}){6}" -f
        $sub, $head, $snapshot.Name, $snapshot.Tabs.Count, $panes, $snapshot.SavedAt, "$esc[0m")

    if ($snapshot.Memo) { Write-Host ("  {0}메모: {1}$esc[0m" -f $sub, $snapshot.Memo) }

    if ($snapshot.Window) {
        $geo = if ($snapshot.Window.Maximized) { '최대화' }
            else { "{0}x{1} 글자 · 위치 {2},{3}" -f $snapshot.Window.Cols, $snapshot.Window.Rows, $snapshot.Window.X, $snapshot.Window.Y }

        Write-Host ("  {0}창: {1}$esc[0m" -f $sub, $geo)
    }

    for ($i = 0; $i -lt $snapshot.Tabs.Count; $i++) {
        $tab = $snapshot.Tabs[$i]
        $color = if ($tab.Color) { "  {0}" -f $tab.Color } else { '' }
        Write-Host ("  탭[{0}] {1}{2}" -f $i, $tab.Title, $color) -ForegroundColor Cyan
        Show-WsTree -Node $tab.Layout -Depth 2
    }
}

function New-WsPaneInitScript {
    # fnc-ignore
    # 복원한 pane이 프로필을 읽은 뒤 실행할 초기화 스크립트를 만든다. (실행 후 스스로 지운다 - dup과 같은 방식)
    # Message를 주면 복원 안내 대신 그 문구를 보여준다. (dup -t)
    param([object]$Pane, [string]$Snapshot, [string]$Message)

    $lines = [System.Collections.Generic.List[string]]::new()

    foreach ($nm in 'SV', 'SVID', 'SVIP', 'SVDIR', 'DST', 'DSTID', 'DSTIP') {
        $value = [string]$Pane.$nm
        if ($value) { $lines.Add(("`$global:{0} = '{1}'" -f $nm, ($value -replace "'", "''"))) }
    }

    foreach ($nm in 'SVPORT', 'DSTPORT') {
        $value = [string]$Pane.$nm
        if ($value) { $lines.Add(("`$global:{0} = {1}" -f $nm, [int]$value)) }
    }

    # 프롬프트(oh-my-posh)가 읽는 환경변수도 같이 맞춘다.
    # wt로 연 탭은 wt를 실행한 pane의 환경변수를 물려받으므로, 이 pane에 없던 값은 지워야 다른 pane의 값이 섞이지 않는다.
    foreach ($pair in @(@('OMP_SV', 'SV'), @('OMP_SVID', 'SVID'), @('OMP_SVIP', 'SVIP'), @('OMP_SVPORT', 'SVPORT'),
            @('OMP_SVDIR', 'SVDIR'), @('OMP_DST', 'DST'), @('OMP_DSTID', 'DSTID'), @('OMP_DSTIP', 'DSTIP'), @('OMP_DSTPORT', 'DSTPORT'))) {
        $value = [string]$Pane.($pair[1])
        if ($value) { $lines.Add(("`$env:{0} = '{1}'" -f $pair[0], ($value -replace "'", "''"))) }
        else { $lines.Add(("Remove-Item Env:{0} -ErrorAction SilentlyContinue" -f $pair[0])) }
    }

    if ($Pane.Title) {
        $lines.Add(("`$env:OMP_TITLE = '{0}'" -f ([string]$Pane.Title -replace "'", "''")))
        $lines.Add('Write-TabTitleSequence $env:OMP_TITLE')
    }
    else { $lines.Add('Remove-Item Env:OMP_TITLE -ErrorAction SilentlyContinue') }

    # ss가 자동으로 붙인 제목인지도 그대로 옮긴다 (자동 제목이어야 다음 ss 때 다시 바뀐다).
    if ($Pane.Title -and [string]$Pane.TitleAuto -eq '1') { $lines.Add("`$env:OMP_TITLE_AUTO = '1'") }
    else { $lines.Add('Remove-Item Env:OMP_TITLE_AUTO -ErrorAction SilentlyContinue') }

    if ($Pane.TabColor) {
        $lines.Add(("`$env:OMP_TABCOLOR = '{0}'" -f ([string]$Pane.TabColor -replace "'", "''")))
        $lines.Add('Write-TabColorSequence $env:OMP_TABCOLOR')
    }
    else { $lines.Add('Remove-Item Env:OMP_TABCOLOR -ErrorAction SilentlyContinue') }

    # 불러온 작업공간 이름은 프롬프트 윗줄 배지(OMP_WS)로 보여준다.
    # dup -t는 스냅샷 이름이 없으므로 물려받은 값을 그대로 둔다 (wt로 연 탭은 실행한 pane의 환경변수를 물려받는다).
    if ($Snapshot) { $lines.Add(("`$env:OMP_WS = '{0}'" -f ($Snapshot -replace "'", "''"))) }

    # 실행 중이던 명령은 스냅샷(ws show)에만 남긴다. 새 세션의 히스토리에 밀어 넣는 방법은
    # 프로필이 올라오기 전이라 동작하지 않아서 안내도 하지 않는다.
    $text = if ($Message) { $Message } else { "ws: 작업공간 [{0}] 복원" -f $Snapshot }
    $lines.Add(("Write-Host '{0}' -ForegroundColor DarkCyan" -f ($text -replace "'", "''")))
    $lines.Add('Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue')

    # ws save 때 자동 접속하기로 한 pane은 변수를 맞춘 뒤 c로 접속한다 (끊으면 그 pane의 셸로 돌아온다).
    if ($Pane.AutoConnect -eq $true -and $Pane.SV) { $lines.Add('ssh-con') }

    $path = Join-Path ([IO.Path]::GetTempPath()) ("ws_{0}.ps1" -f [guid]::NewGuid().ToString('N'))
    Set-Content -LiteralPath $path -Value $lines -Encoding utf8BOM
    $path
}

function Add-WsSplitArgs {
    # fnc-ignore
    # 분할 트리를 wt 인자로 펼친다. 분할할 때마다 대상 pane을 focus-pane으로 지정해 순서가 어긋나지 않게 한다.
    param([object]$Node, [int]$PaneId, [object]$Context)

    if ($Node.Kind -ne 'split') { return }

    $Context.Counter++
    $newId = $Context.Counter

    # 새로 만드는 pane에는 뒤쪽(Second) 가지의 첫 pane이 들어간다.
    $leaf = @(Get-WsLeafPanes -Node $Node.Second)[0]
    $init = New-WsPaneInitScript -Pane $leaf -Snapshot $Context.Snapshot -Message ([string]$Context.Message)
    $Context.Scripts.Add($init)

    $ratio = [Math]::Min(0.95, [Math]::Max(0.05, [double]$Node.Ratio))
    $cwd = if ($leaf.Cwd -and (Test-Path -LiteralPath $leaf.Cwd)) { [string]$leaf.Cwd } else { $HOME }

    $Context.Args.AddRange([string[]]@(
            ';', 'focus-pane', '-t', ([string]$PaneId),
            ';', 'split-pane', ("-{0}" -f $Node.Dir), '-s', $ratio.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture),
            '-d', $cwd, $Context.Shell, '-NoExit', '-File', $init
        ))

    Add-WsSplitArgs -Node $Node.First -PaneId $PaneId -Context $Context
    Add-WsSplitArgs -Node $Node.Second -PaneId $newId -Context $Context
}

function Restore-WsSnapshot {
    # fnc-ignore
    # 스냅샷대로 탭과 분할을 다시 만든다. (ws load)
    param([string]$Name, [switch]$Here)

    $file = Join-Path $global:ws_store_dir ("{0}.json" -f $Name)

    if (-not (Test-Path -LiteralPath $file)) {
        Write-Error ("스냅샷을 찾지 못했습니다: {0}   (목록: ws)" -f $Name)
        return
    }

    if (-not (Get-Command wt -ErrorAction SilentlyContinue)) {
        Write-Error "wt(Windows Terminal)를 찾을 수 없습니다."
        return
    }

    $snapshot = Get-Content -LiteralPath $file -Raw -Encoding utf8 | ConvertFrom-Json
    $shell = (Get-Process -Id $PID).Path

    $context = [pscustomobject]@{
        Args     = [System.Collections.Generic.List[string]]::new()
        Scripts  = [System.Collections.Generic.List[string]]::new()
        Counter  = 0
        Shell    = $shell
        Snapshot = [string]$snapshot.Name
    }

    $first = $true

    foreach ($tab in $snapshot.Tabs) {
        $leaf = @(Get-WsLeafPanes -Node $tab.Layout)[0]
        $init = New-WsPaneInitScript -Pane $leaf -Snapshot $snapshot.Name
        $context.Scripts.Add($init)
        $context.Counter = 0

        $cwd = if ($leaf.Cwd -and (Test-Path -LiteralPath $leaf.Cwd)) { [string]$leaf.Cwd } else { $HOME }

        if (-not $first) { $context.Args.Add(';') }
        $first = $false

        # --title/--tabColor로 지정하면 WT가 그 값을 고정해 이후 셸이 보내는 제목·색(tb/tc)이 무시된다.
        # 그래서 제목과 색은 각 pane의 초기화 스크립트가 셸에서 지정하게 둔다.
        $context.Args.AddRange([string[]]@('new-tab', '-d', $cwd, $shell, '-NoExit', '-File', $init))

        Add-WsSplitArgs -Node $tab.Layout -PaneId 0 -Context $context
    }

    # 기본은 새 창이다. -here면 지금 창에 탭으로 붙인다.
    $window = if ($Here) { '0' } else { "ws-{0}" -f [guid]::NewGuid().ToString('N').Substring(0, 6) }
    $panes = @($context.Scripts).Count

    Write-Host ("복원: [{0}]  탭 {1} · pane {2}  ->  {3}" -f
        $snapshot.Name, $snapshot.Tabs.Count, $panes, $(if ($Here) { '현재 창에 탭 추가' } else { '새 창' })) -ForegroundColor Green

    # 새 창으로 열 때는 저장해 둔 크기로 먼저 띄우고(--size), 연 뒤에 픽셀 단위로 정확히 맞춘다.
    # (창 옵션은 첫 하위 명령보다 앞에 와야 한다)
    $prefix = @()
    $restoreWindow = (-not $Here -and $snapshot.Window)
    $before = @()

    if ($restoreWindow) {
        if ($snapshot.Window.Maximized) {
            $prefix += '--maximized'
        }
        elseif ([int]$snapshot.Window.Cols -gt 0 -and [int]$snapshot.Window.Rows -gt 0) {
            $prefix += @('--size', ("{0},{1}" -f [int]$snapshot.Window.Cols, [int]$snapshot.Window.Rows))
            $prefix += @('--pos', ("{0},{1}" -f [int]$snapshot.Window.X, [int]$snapshot.Window.Y))
        }

        try { $before = @(Get-WsTerminalWindowHandles) } catch { $before = @() }
    }

    # 인자는 splat으로 넘긴다 - 배열을 그대로 넘기면 한 덩어리로 전달될 수 있다 (dup과 같은 방식).
    $wtArgs = @($prefix) + @($context.Args)
    & wt -w $window @wtArgs

    if ($LASTEXITCODE -ne 0) {
        $context.Scripts | ForEach-Object { Remove-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue }
        Write-Error ("복원에 실패했습니다 (exit code: {0})" -f $LASTEXITCODE)
        return
    }

    if (-not $restoreWindow) { return }

    # 새로 열린 창을 찾아 저장해 둔 크기·위치에 그대로 맞춘다.
    $deadline = (Get-Date).AddSeconds(6)

    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300

        $new = @(Get-WsTerminalWindowHandles | Where-Object { $before -notcontains $_ })
        if ($new.Count -eq 0) { continue }

        try { Set-WsWindowPlacement -Handle $new[0] -Window $snapshot.Window }
        catch { Write-Warning ("창 크기·위치를 맞추지 못했습니다: {0}" -f $_.Exception.Message) }

        break
    }
}

function Copy-WsActiveTab {
    # fnc-ignore
    # 지금 탭의 분할 구조·비율과 각 pane의 상태(SV/DST/SVDIR·경로·제목·탭 색)를 읽어 새 탭으로 그대로 연다. (dup -t)
    # ws save/load와 같은 방법을 쓰되 이 탭만 읽고, 스냅샷 파일은 남기지 않는다.
    if (-not [IO.Directory]::Exists($global:ws_req_dir)) {
        $null = [IO.Directory]::CreateDirectory($global:ws_req_dir)
    }

    # 모아서 지운 뒤에 늦게 답한 pane의 응답 파일이 남을 수 있다. 쌓이지 않게 지난 것을 먼저 치운다.
    Get-ChildItem -LiteralPath $global:ws_req_dir -Filter 'reply-*.json' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-1) } |
        Remove-Item -Force -ErrorAction SilentlyContinue

    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $selfMarker = "ws:{0}" -f $PID
    $requestPath = Join-Path $global:ws_req_dir ("wsreq-{0}" -f $id)
    $releasePath = Join-Path $global:ws_req_dir ("wsrel-{0}" -f $id)

    # 이 pane은 명령을 실행 중이라 감시기가 돌지 못한다. 요청이 쌓였다가 끝난 뒤 뒤늦게 처리되지 않게 잠시 끈다.
    $agent = $global:ws_agent
    if ($agent) { $agent.EnableRaisingEvents = $false }

    $layout = $null
    $problem = ''
    $states = @{}

    try {
        # 이 pane의 상태는 직접 적는다 (화면에서 찾을 표식도 함께 단다).
        Invoke-WsPaneRequest -Path $requestPath

        # 표식이 탭 이름에 보여야 내 창을 찾는다. WT가 제목을 반영할 때까지 잠깐 되풀이한다.
        # 다른 pane에는 탭에 pane이 여럿일 때만 요청을 보낸다 (Get-WsTerminalLayout -SettleMs).
        $deadline = (Get-Date).AddSeconds(3)

        while (-not $layout -and (Get-Date) -lt $deadline) {
            try { $layout = Get-WsTerminalLayout -SelfMarker $selfMarker -RequestPath $requestPath -ActiveOnly -SettleMs 1500 }
            catch { $problem = $_.Exception.Message; break }

            if (-not $layout) { Start-Sleep -Milliseconds 100 }
        }

        foreach ($reply in @(Get-ChildItem -LiteralPath $global:ws_req_dir -Filter ("reply-{0}-*.json" -f $id) -ErrorAction SilentlyContinue)) {
            try {
                $state = Get-Content -LiteralPath $reply.FullName -Raw -Encoding utf8 | ConvertFrom-Json
                $states[[string]$state.Marker] = $state
            }
            catch { }

            Remove-Item -LiteralPath $reply.FullName -Force -ErrorAction SilentlyContinue
        }
    }
    finally {
        # 다른 pane에 요청을 보냈으면 표식을 되돌리게 하고, 이 pane은 직접 되돌린다.
        if (Test-Path -LiteralPath $requestPath) {
            Set-Content -LiteralPath $releasePath -Value $id -Encoding utf8
        }

        Write-TabTitleSequence ([string]$env:OMP_TITLE)
        Remove-Item -LiteralPath $requestPath, $releasePath -Force -ErrorAction SilentlyContinue

        if ($agent) { $agent.EnableRaisingEvents = $true }
    }

    if (-not $layout) {
        if ($problem) { Write-Error ("화면 구조를 읽지 못했습니다: {0}" -f $problem) }
        else { Write-Error "내 창을 찾지 못했습니다. (탭 제목을 셸이 바꿀 수 있어야 합니다 - WT 프로필의 suppressApplicationTitle: false)" }
        return
    }

    $panes = @(@($layout.Tabs)[0].Panes)

    if ($panes.Count -eq 0) {
        Write-Error "지금 탭의 pane을 읽지 못했습니다."
        return
    }

    $tree = ConvertTo-WsPaneTree -Panes $panes
    $leaves = @(Get-WsLeafPanes -Node $tree)
    $used = @{}
    $missing = @()

    foreach ($leaf in $leaves) {
        if ($leaf.Name -and $states.ContainsKey($leaf.Name) -and -not $used.ContainsKey($leaf.Name)) {
            Set-WsPaneState -Leaf $leaf -State $states[$leaf.Name]
            $used[$leaf.Name] = $true
        }
        else {
            # 상태를 못 읽은 pane은 자리만 맞춘 빈 pane(홈 폴더)으로 연다. 원격 셸이 붙인 제목 같은 것이 고정되지 않게 제목도 넘기지 않는다.
            Add-Member -InputObject $leaf -NotePropertyName Responded -NotePropertyValue $false -Force
            $missing += $leaf
        }
    }

    $shell = (Get-Process -Id $PID).Path

    $context = [pscustomobject]@{
        Args     = [System.Collections.Generic.List[string]]::new()
        Scripts  = [System.Collections.Generic.List[string]]::new()
        Counter  = 0
        Shell    = $shell
        Snapshot = ''
        Message  = 'dup: 탭을 복제했습니다.'
    }

    $first = $leaves[0]
    $init = New-WsPaneInitScript -Pane $first -Message $context.Message
    $context.Scripts.Add($init)

    $cwd = if ($first.Cwd -and (Test-Path -LiteralPath $first.Cwd)) { [string]$first.Cwd } else { $HOME }

    # --title/--tabColor는 WT가 값을 고정하므로 쓰지 않는다 (ws load와 같은 이유 - 제목·색은 각 pane의 초기화 스크립트가 지정).
    $context.Args.AddRange([string[]]@('new-tab', '-d', $cwd, $shell, '-NoExit', '-File', $init))
    Add-WsSplitArgs -Node $tree -PaneId 0 -Context $context

    # 새 탭에서도 명령을 실행한 자리에 해당하는 pane에 포커스를 둔다.
    # pane 번호는 Add-WsSplitArgs가 분할할 때 매긴 순서와 같다 (첫 pane 0, 분할마다 1씩).
    if ($leaves.Count -gt 1) {
        $walk = @{ Counter = 0; Found = -1 }
        $visit = {
            param([object]$Node, [int]$PaneId)

            if ($Node.Kind -eq 'pane') {
                if ($Node.Pane.Name -eq $selfMarker) { $walk.Found = $PaneId }
                return
            }

            $walk.Counter++
            $newId = $walk.Counter
            & $visit $Node.First $PaneId
            & $visit $Node.Second $newId
        }

        & $visit $tree 0

        if ($walk.Found -ge 0) {
            $context.Args.AddRange([string[]]@(';', 'focus-pane', '-t', ([string]$walk.Found)))
        }
    }

    $wtArgs = @($context.Args)
    & wt -w 0 @wtArgs

    if ($LASTEXITCODE -ne 0) {
        $context.Scripts | ForEach-Object { Remove-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue }
        Write-Error ("탭 복제에 실패했습니다 (exit code: {0})" -f $LASTEXITCODE)
        return
    }

    Write-Host ("탭 복제: pane {0}개  ->  새 탭" -f $leaves.Count) -ForegroundColor Green

    if ($missing.Count -gt 0) {
        Write-Host ("상태를 읽지 못한 pane {0}개 - 홈 폴더의 빈 pane으로 열었습니다." -f $missing.Count) -ForegroundColor Yellow

        foreach ($leaf in $missing) {
            $label = if ($leaf.Name) { "   (제목: {0})" -f $leaf.Name } else { '' }
            Write-Host ("  {0} pane{1}" -f (Get-WsPaneSpot -Pane $leaf -All $panes), $label) -ForegroundColor Yellow
        }

        Write-Host "  명령 실행 중(ssh 접속 등)인 pane은 답할 수 없습니다. 프로필을 바꾼 뒤 열어 둔 pane이면 . `$PROFILE 을 한 번 실행해 주세요." -ForegroundColor DarkCyan
    }
}

function Get-WsSnapshotList {
    # fnc-ignore
    # 저장된 스냅샷 목록을 읽는다.
    if (-not [IO.Directory]::Exists($global:ws_store_dir)) { return @() }

    foreach ($file in @(Get-ChildItem -LiteralPath $global:ws_store_dir -Filter '*.json' -ErrorAction SilentlyContinue | Sort-Object Name)) {
        try {
            $snapshot = Get-Content -LiteralPath $file.FullName -Raw -Encoding utf8 | ConvertFrom-Json
            $panes = 0
            foreach ($tab in $snapshot.Tabs) { $panes += @(Get-WsLeafPanes -Node $tab.Layout).Count }

            [pscustomobject]@{
                Name    = [string]$snapshot.Name
                Tabs    = @($snapshot.Tabs).Count
                Panes   = $panes
                SavedAt = [string]$snapshot.SavedAt
                Memo    = [string]$snapshot.Memo
            }
        }
        catch {
            [pscustomobject]@{ Name = $file.BaseName; Tabs = 0; Panes = 0; SavedAt = '읽기 실패'; Memo = '' }
        }
    }
}

function ws {
    # 터미널 작업공간(탭 순서·분할·각 pane의 SV/경로)을 저장하고 그대로 다시 연다. (ws / ws save 이름 / ws show 이름 / ws load 이름 [-here] / ws rm 이름 / ws rename 이전 새이름)
    param(
        [Parameter(Position = 0)][string]$Action,
        [Parameter(Position = 1)][string]$Name,
        [Parameter(Position = 2)][string]$NewName,
        [Alias('m')][string]$Memo,
        [Alias('f')][switch]$Force,
        [Alias('y')][switch]$Yes,
        [switch]$Here
    )

    $esc = [char]27
    $sub = "$esc[38;5;245m"

    if (-not $Action -or $Action -in 'list', 'ls') {
        $items = @(Get-WsSnapshotList)

        if ($items.Count -eq 0) {
            Write-Host "저장된 작업공간이 없습니다." -ForegroundColor Yellow
            Write-Host ("  {0}새 탭에서 ws save <이름> 으로 저장합니다.$esc[0m" -f $sub)
            return
        }

        Write-Host ("{0}workspace:$esc[0m {1}개  {0}({2})$esc[0m" -f $sub, $items.Count, $global:ws_store_dir)

        foreach ($item in $items) {
            Write-Host ("  {0,-16}" -f $item.Name) -NoNewline -ForegroundColor Green
            Write-Host ("탭 {0} · pane {1}   {2}{3}" -f $item.Tabs, $item.Panes, $sub, $item.SavedAt) -NoNewline
            Write-Host ("{0}  {1}$esc[0m" -f $sub, $item.Memo)
        }

        return
    }

    switch -Regex ($Action) {
        '^(save|s)$' {
            if (-not $Name) { Write-Host "사용법: ws save <이름> [-m 메모] [-f 응답 없는 pane도 저장]" -ForegroundColor Yellow; return }
            Save-WsSnapshot -Name $Name -Memo $Memo -Force:$Force -Yes:$Yes
        }
        '^(load|l)$' {
            if (-not $Name) { Write-Host "사용법: ws load <이름> [-here 현재 창에 탭으로 추가]" -ForegroundColor Yellow; return }
            Restore-WsSnapshot -Name $Name -Here:$Here
        }
        '^(show|view)$' {
            if (-not $Name) { Write-Host "사용법: ws show <이름>" -ForegroundColor Yellow; return }
            Show-WsSnapshot -Name $Name
        }
        '^(rm|remove|del|delete)$' {
            if (-not $Name) { Write-Host "사용법: ws rm <이름>" -ForegroundColor Yellow; return }
            $file = Join-Path $global:ws_store_dir ("{0}.json" -f $Name)

            if (-not (Test-Path -LiteralPath $file)) { Write-Error ("스냅샷을 찾지 못했습니다: {0}" -f $Name); return }

            if (-not $Yes) {
                Write-Host ("[{0}] 스냅샷을 지울까요? " -f $Name) -ForegroundColor Yellow -NoNewline
                if ((Read-Host "(y/N)") -notmatch '^(y|yes)$') { Write-Host "취소했습니다." -ForegroundColor DarkGray; return }
            }

            Remove-Item -LiteralPath $file -Force
            Write-Host ("지웠습니다: {0}" -f $Name) -ForegroundColor Green
        }
        '^(rename|mv)$' {
            if (-not $Name -or -not $NewName) { Write-Host "사용법: ws rename <이전이름> <새이름>" -ForegroundColor Yellow; return }

            $file = Join-Path $global:ws_store_dir ("{0}.json" -f $Name)
            $target = Join-Path $global:ws_store_dir ("{0}.json" -f $NewName)

            if (-not (Test-Path -LiteralPath $file)) { Write-Error ("스냅샷을 찾지 못했습니다: {0}" -f $Name); return }
            if (Test-Path -LiteralPath $target) { Write-Error ("이미 있는 이름입니다: {0}" -f $NewName); return }

            $snapshot = Get-Content -LiteralPath $file -Raw -Encoding utf8 | ConvertFrom-Json
            $snapshot.Name = $NewName
            $snapshot | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $target -Encoding utf8
            Remove-Item -LiteralPath $file -Force
            Write-Host ("이름을 바꿨습니다: {0} -> {1}" -f $Name, $NewName) -ForegroundColor Green
        }
        default {
            Write-Host "사용법: ws [list] | ws save <이름> [-m 메모] [-f] | ws show <이름> | ws load <이름> [-here] | ws rm <이름> | ws rename <이전> <새이름>" -ForegroundColor Yellow
        }
    }
}

# ws 자동완성: 동작 이름과 저장된 스냅샷 이름을 후보로 보여준다.
Register-ArgumentCompleter -CommandName ws -ParameterName Action -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    foreach ($action in 'save', 'load', 'show', 'list', 'rm', 'rename') {
        if ($action -like "$wordToComplete*") {
            [System.Management.Automation.CompletionResult]::new($action, $action, 'ParameterValue', $action)
        }
    }
}

Register-ArgumentCompleter -CommandName ws -ParameterName Name -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    if (-not (Get-Command Get-WsSnapshotList -ErrorAction SilentlyContinue)) { return }

    foreach ($item in @(Get-WsSnapshotList)) {
        if ($item.Name -like "$wordToComplete*") {
            $text = if ($item.Name -match '\s') { "'{0}'" -f $item.Name } else { $item.Name }
            [System.Management.Automation.CompletionResult]::new($text, $item.Name, 'ParameterValue',
                ("탭 {0} · pane {1} · {2}" -f $item.Tabs, $item.Panes, $item.SavedAt))
        }
    }
}

# 이 pane도 스냅샷 요청에 답할 수 있게 감시기를 건다 (WT 안에서만).
Register-WsPaneAgent

#########################################################
# 터미널 작업공간 스냅샷 (ws) 영역 End
#########################################################


#########################################################
# 탐색기 탭 세트 (fld) 영역 Start
#########################################################
# 여러 폴더를 파일 탐색기 한 창의 탭으로 열고, 탭 묶음을 이름 붙인 세트로 저장·관리한다.
# 탐색기에는 탭을 여는 공식 명령이 없어 새 탭은 "새 탭 추가" 버튼(AutomationId AddButton)을 UI Automation으로 누르고,
# 경로 이동·열린 탭 조회는 Shell.Application COM으로 한다. (Windows 11 25H2에서 실측)
# 실측한 제약: Navigate2의 새 탭 플래그(0x800)는 무시되고, 탭 객체의 Quit()은 탭을 닫지 못한다.
#             Navigate2는 ::{GUID}를 받지 못해 shell:::{GUID}로 바꿔 넘긴다.

# 세트 저장 파일 - 프로필 폴더의 fld\ (ws의 workspaces\ 와 같은 높이, 명령마다 폴더 하나, 저장소 미반영).
# 시험할 때는 이 변수를 임시 경로로 돌린다.
$global:fld_store_file = Join-Path (Split-Path -Parent $PROFILE.CurrentUserCurrentHost) 'fld\fld.json'
# 예전 위치(workspaces\fld\fld.json, 그 전의 프로필 폴더 fld.json)에 남은 세트 파일은 처음 한 번 새 위치로 옮긴다 (다른 PC에 프로필을 옮겼을 때 대비)
# 새 위치에 이미 있으면 손대지 않는다. workspaces\fld 폴더는 옮긴 뒤 비었을 때만 지운다.
$fld_profile_dir = Split-Path -Parent $PROFILE.CurrentUserCurrentHost
foreach ($fld_old_store in (Join-Path $fld_profile_dir 'workspaces\fld\fld.json'), (Join-Path $fld_profile_dir 'fld.json')) {
    if ((Test-Path -LiteralPath $fld_old_store) -and -not (Test-Path -LiteralPath $global:fld_store_file)) {
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $global:fld_store_file) -Force
        # 여러 pane이 동시에 프로필을 읽어 먼저 옮겨 간 경우에도 오류를 내지 않는다.
        Move-Item -LiteralPath $fld_old_store -Destination $global:fld_store_file -ErrorAction Ignore
        $fld_old_dir = Split-Path -Parent $fld_old_store
        if ($fld_old_dir -ne $fld_profile_dir -and (Test-Path -LiteralPath $fld_old_dir) -and -not (Get-ChildItem -LiteralPath $fld_old_dir -Force)) {
            Remove-Item -LiteralPath $fld_old_dir -ErrorAction Ignore
        }
    }
}
Remove-Variable fld_profile_dir, fld_old_store, fld_old_dir -ErrorAction Ignore

function Read-FldSets {
    # fnc-ignore
    # 세트 파일을 저장된 순서대로 읽는다. 파일이 없거나 비었으면 빈 목록 (이름은 대소문자 무시)
    $sets = [ordered]@{}
    if (Test-Path -LiteralPath $global:fld_store_file) {
        $json = Get-Content -LiteralPath $global:fld_store_file -Raw -Encoding utf8
        if ($json) {
            $obj = ConvertFrom-Json $json -AsHashtable
            foreach ($k in $obj.Keys) { $sets[$k] = @($obj[$k] | Where-Object { $_ }) }
        }
    }
    $sets
}

function Write-FldSets {
    # fnc-ignore
    param($Sets)
    $dir = Split-Path -Parent $global:fld_store_file
    if (-not [IO.Directory]::Exists($dir)) { $null = [IO.Directory]::CreateDirectory($dir) }
    ConvertTo-Json -InputObject $Sets -Depth 3 | Set-Content -LiteralPath $global:fld_store_file -Encoding utf8
}

function Show-FldSet {
    # fnc-ignore
    # 세트 하나를 순번과 함께 출력한다 (순번은 -Remove에 쓴다)
    param([string]$SetName, $Paths)
    $Paths = @($Paths)
    "[$SetName] $($Paths.Count)개"
    for ($i = 0; $i -lt $Paths.Count; $i++) { '  {0,2}  {1}' -f ($i + 1), $Paths[$i] }
}

function Resolve-FldPath {
    # fnc-ignore
    # 파일시스템 폴더는 전체 경로로, 셸 경로는 shell: 형식으로 돌려준다(Navigate2는 ::{GUID}를 못 받음). 폴더가 아니면 $null
    param([string]$Path)
    if ($Path -match '^::') { return "shell:$Path" }
    if ($Path -match '^shell:') { return $Path }
    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $resolved -or $resolved.Provider.Name -ne 'FileSystem' -or -not (Test-Path -LiteralPath $resolved.ProviderPath -PathType Container)) { return $null }
    [IO.Path]::TrimEndingDirectorySeparator($resolved.ProviderPath)
}

function Get-FldPathKey {
    # fnc-ignore
    # 비교용 키. 이미 사라진 폴더도 세트에서 뺄 수 있게, 없는 경로는 문자열로만 전체 경로로 만든다
    param([string]$Path)
    if ($Path -match '^(::|shell:)') { $Path = $Path -replace '^shell:(?=::)', '' }
    else {
        $resolved = Resolve-FldPath $Path
        $Path = if ($resolved) { $resolved } else { [IO.Path]::GetFullPath($Path, (Get-Location -PSProvider FileSystem).ProviderPath) }
    }
    [IO.Path]::TrimEndingDirectorySeparator($Path)
}

function Get-FldTabPath {
    # fnc-ignore
    # 탐색기 탭(COM 창 객체)이 보여 주는 폴더 경로. 특수 폴더는 ::{GUID}, 읽을 수 없으면 $null
    param($Tab)
    try { $Tab.Document.Folder.Self.Path } catch { $null }
}

function Wait-FldCondition {
    # fnc-ignore
    # 조건 스크립트블록이 값을 돌려줄 때까지 기다린다. 시간 초과면 $null
    # (스크립트블록은 호출한 함수의 변수를 그대로 읽으므로 여기 변수 이름은 겹치지 않게 둔다)
    param([scriptblock]$Condition, [int]$TimeoutMs = 5000)
    $fldWaitSw = [Diagnostics.Stopwatch]::StartNew()
    do {
        $fldWaitResult = & $Condition
        if ($fldWaitResult) { return $fldWaitResult }
        Start-Sleep -Milliseconds 50
    } while ($fldWaitSw.ElapsedMilliseconds -lt $TimeoutMs)
}

function Find-FldNewTab {
    # fnc-ignore
    # $Before에 없던(새로 생긴) 탭 객체. 같은 COM 객체는 같은 RCW로 돌아오므로 참조로 비교한다. -Hwnd를 주면 그 창 안에서만 찾는다
    param($Shell, $Before, [long]$Hwnd = 0)
    foreach ($w in $Shell.Windows()) {
        try { $h = [long]$w.HWND } catch { continue }  # 닫히는 중인 창
        if ($Hwnd -and $h -ne $Hwnd) { continue }
        if (-not ($Before | Where-Object { [object]::ReferenceEquals($_, $w) })) { return $w }
    }
}

function Set-FldTabPath {
    # fnc-ignore
    # 탭을 경로로 옮기고 이동이 끝날 때까지 잠깐 기다린다. 실패하면 경고하고 $false (탭은 기본 위치로 남는다)
    param($Tab, [string]$Path)
    $start = Get-FldTabPath $Tab
    try { $Tab.Navigate2($Path) }
    catch { Write-Warning "이동 실패: $Path ($($_.Exception.Message))"; return $false }
    # 탭이 알려 주는 경로에는 shell: 접두어가 없어 떼고 비교하고, 표기가 다른 셸 경로는 시작 위치에서 바뀌었으면 이동한 것으로 본다
    $want = $Path -replace '^shell:(?=::)', ''
    $null = Wait-FldCondition { $now = Get-FldTabPath $Tab; $now -eq $want -or ($now -and $now -ne $start) } 3000
    $true
}

function Open-FldWindow {
    # fnc-ignore
    # 새 탐색기 창을 열어 경로들을 차례로 탭으로 연다. 연 탭 수를 돌려준다
    param([string[]]$Paths)
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    $shell = New-Object -ComObject Shell.Application

    # 인자 없이 새 창을 띄우고(경로 인자 따옴표 문제를 피함), 새로 생긴 탭을 첫 경로로 옮긴다
    $before = @($shell.Windows())
    Start-Process explorer.exe
    $tab = Wait-FldCondition { Find-FldNewTab $shell $before } 10000
    if (-not $tab) { throw '새 탐색기 창이 열리지 않았습니다.' }
    $hwnd = [long]$tab.HWND
    $opened = [int](Set-FldTabPath $tab $Paths[0])

    $ui = [Windows.Automation.AutomationElement]::FromHandle([IntPtr]$hwnd)
    $addCond = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty, 'AddButton')
    foreach ($p in $Paths | Select-Object -Skip 1) {
        $add = Wait-FldCondition { try { $ui.FindFirst([Windows.Automation.TreeScope]::Descendants, $addCond) } catch { $null } }
        if (-not $add) { throw '탐색기의 "새 탭 추가" 버튼을 찾지 못했습니다.' }
        $before = @($shell.Windows())
        $add.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        $tab = Wait-FldCondition { Find-FldNewTab $shell $before $hwnd }
        if (-not $tab) { Write-Warning "새 탭이 생기지 않아 건너뜀: $p"; continue }
        if (Set-FldTabPath $tab $p) { $opened++ }
    }
    $opened
}

function Get-FldFrontWindow {
    # fnc-ignore
    # 여러 탐색기 창 중 Z-order가 가장 앞인 창의 핸들
    param([long[]]$Hwnds)
    if (-not ('FldNative.User32' -as [type])) {
        Add-Type -Namespace FldNative -Name User32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetTopWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);
'@
    }
    $h = [FldNative.User32]::GetTopWindow([IntPtr]::Zero)
    while ($h -ne [IntPtr]::Zero) {
        if ($h.ToInt64() -in $Hwnds) { return $h.ToInt64() }
        $h = [FldNative.User32]::GetWindow($h, 2)  # GW_HWNDNEXT
    }
    $Hwnds[0]
}

function Get-FldTabStripNames {
    # fnc-ignore
    # 창의 탭 줄에 보이는 탭 이름(폴더 표시 이름)을 화면 순서대로. 최소화된 창은 탭 줄이 없어 빈 목록
    param([long]$Hwnd)
    try {
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
        $cond = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::TabItem)
        @([Windows.Automation.AutomationElement]::FromHandle([IntPtr]$Hwnd).FindAll([Windows.Automation.TreeScope]::Descendants, $cond) | ForEach-Object { $_.Current.Name })
    }
    catch { @() }
}

function Get-FldScreenOrder {
    # fnc-ignore
    # COM은 탭을 연 순서로 돌려주므로 탭을 끌어 옮긴 창은 화면 순서와 다르다(실측) → 탭 줄의 이름 순서대로 다시 늘어놓는다.
    # 탭 줄에는 경로 없이 이름만 있어 COM의 LocationName과 짝짓고, 같은 이름끼리는 연 순서를 따른다.
    # 탭 줄을 못 읽거나(최소화된 창) 짝이 안 맞으면 연 순서 그대로 돌려주고 경고한다.
    param([long]$Hwnd, $Tabs)
    $Tabs = @($Tabs)
    $names = @(Get-FldTabStripNames $Hwnd)
    $left = [Collections.Generic.List[object]]::new()
    foreach ($t in $Tabs) { $left.Add($t) }
    $ordered = [Collections.Generic.List[object]]::new()
    foreach ($n in $names) {
        $i = -1
        for ($j = 0; $j -lt $left.Count; $j++) { if ($left[$j].LocationName -eq $n) { $i = $j; break } }
        if ($i -lt 0) { break }
        $ordered.Add($left[$i])
        $left.RemoveAt($i)
    }
    if ($names.Count -ne $Tabs.Count -or $left.Count -gt 0) {
        Write-Warning '화면의 탭 순서를 읽지 못해 탭을 연 순서대로 저장합니다. (창이 최소화돼 있으면 생긴다)'
        return $Tabs
    }
    $ordered
}

function Get-FldFrontTabs {
    # fnc-ignore
    # 가장 앞의 탐색기 창에 열린 탭들의 경로를 화면의 탭 순서대로 (특수 폴더는 다시 열 수 있게 shell:::{GUID}로 바꾼다)
    $shell = New-Object -ComObject Shell.Application
    $tabs = @($shell.Windows() | Where-Object { Get-FldTabPath $_ })
    if (-not $tabs) { throw '열려 있는 탐색기 창이 없습니다.' }
    $hwnds = @($tabs | ForEach-Object { [long]$_.HWND } | Select-Object -Unique)
    $front = if ($hwnds.Count -gt 1) { Get-FldFrontWindow $hwnds } else { $hwnds[0] }
    $tabs = @(Get-FldScreenOrder $front @($tabs | Where-Object { [long]$_.HWND -eq $front }))
    @($tabs | ForEach-Object { (Get-FldTabPath $_) -replace '^::', 'shell:::' })
}

function fld {
    # 여러 폴더를 탐색기 한 창의 탭으로 연다(인자 없으면 현재 폴더). 탭 묶음을 세트로 저장·추가·제거 (-l 세트 목록, -h 사용법)
    [CmdletBinding(DefaultParameterSetName = 'Open')]
    param(
        [Parameter(ParameterSetName = 'Open')][Alias('o')][switch]$Open,
        [Parameter(ParameterSetName = 'Save')][Alias('s')][switch]$Save,
        [Parameter(ParameterSetName = 'Add')][Alias('a')][switch]$Add,
        [Parameter(ParameterSetName = 'Remove')][Alias('rm')][switch]$Remove,
        [Parameter(ParameterSetName = 'Delete')][Alias('del')][switch]$Delete,
        [Parameter(ParameterSetName = 'List')][Alias('l', 'ls')][switch]$List,
        [Parameter(ParameterSetName = 'Help')][Alias('h')][switch]$Help,
        [Parameter(Position = 0)][string]$Name,
        [Parameter(Position = 1, ValueFromRemainingArguments)][string[]]$Path,
        [Parameter(ParameterSetName = 'Save')][switch]$Force
    )

    if ($Help -or $Name -match '^(--?help|[-/]\?|/h)$') {
        # 설명 시작 칸을 맞추려고 한글(2칸) 폭 기준으로 공백을 넣었다
        Write-Host "사용법: fld [세트|경로]...                 새 탐색기 창 하나에 탭으로 연다 (생략하면 현재 폴더, 세트와 경로를 섞어도 된다)" -ForegroundColor Yellow
        Write-Host "        fld -List [세트]                   세트 목록 / 세트 내용" -ForegroundColor Yellow
        Write-Host "        fld -Save <세트> [-Force]          가장 앞의 탐색기 창에 열린 탭들을 세트로 저장 (-Force: 덮어쓰기)" -ForegroundColor Yellow
        Write-Host "        fld -Add <세트> [경로...]          세트에 폴더 추가 (경로를 생략하면 현재 위치, 없는 세트는 새로 만든다)" -ForegroundColor Yellow
        Write-Host "        fld -Remove <세트> <경로|번호>...  세트에서 제거 (번호는 목록의 순번)" -ForegroundColor Yellow
        Write-Host "        fld -Delete <세트>                 세트 삭제" -ForegroundColor Yellow
        Write-Host "  짧은 옵션: -l(-ls) -s -a -rm -del. 여는 것은 옵션이 필요 없다(-o 를 붙여도 같다). 세트 이름은 Tab 자동완성." -ForegroundColor DarkCyan
        Write-Host "  내 PC 같은 특수 폴더는 따옴표로 감싼다: fld -a 작업 '::{20D04FE0-3AEA-1069-A2D8-08002B30309D}'" -ForegroundColor DarkCyan
        Write-Host "  세트 파일: $global:fld_store_file" -ForegroundColor DarkCyan
        return
    }

    # 안의 COM·UI Automation 오류까지 한 번에 잡아 Write-Error 한 줄로 알린다
    $ErrorActionPreference = 'Stop'
    try {
        $mode = $PSCmdlet.ParameterSetName
        if ($mode -notin 'Open', 'List' -and -not $Name) { throw '세트 이름을 지정하세요. (사용법: fld -h)' }
        $sets = Read-FldSets

        switch ($mode) {
            'Open' {
                # 아무것도 주지 않으면 지금 있는 폴더를 연다.
                $targets = @(@($Name) + @($Path) | Where-Object { $_ })
                if (-not $targets) { $targets = @('.') }
                $expanded = foreach ($t in $targets) { if ($sets.Contains($t)) { $sets[$t] } else { $t } }
                $ok = @(foreach ($p in $expanded) {
                        $r = Resolve-FldPath $p
                        if ($r) { $r } else { Write-Warning "폴더가 없어 건너뜀: $p" }
                    })
                if (-not $ok) { throw '열 수 있는 폴더가 없습니다.' }
                $n = Open-FldWindow $ok
                "탭 ${n}개를 열었습니다."
            }
            'Save' {
                if ($sets.Contains($Name) -and -not $Force) { throw "이미 있는 세트입니다: $Name (덮어쓰려면 -Force)" }
                $tabs = @(Get-FldFrontTabs)
                $sets[$Name] = $tabs
                Write-FldSets $sets
                Show-FldSet $Name $tabs
            }
            'Add' {
                $cur = @($sets[$Name] | Where-Object { $_ })
                $keys = @($cur | ForEach-Object { Get-FldPathKey $_ })
                foreach ($p in ($Path ? $Path : '.')) {
                    $r = Resolve-FldPath $p
                    if (-not $r) { Write-Warning "폴더가 아니어서 건너뜀: $p"; continue }
                    if ((Get-FldPathKey $r) -in $keys) { Write-Warning "이미 있음: $r"; continue }
                    $cur += $r
                    $keys += Get-FldPathKey $r
                }
                $sets[$Name] = $cur
                Write-FldSets $sets
                Show-FldSet $Name $cur
            }
            'Remove' {
                if (-not $sets.Contains($Name)) { throw "없는 세트입니다: $Name" }
                if (-not $Path) { throw '제거할 경로나 번호를 지정하세요.' }
                $cur = @($sets[$Name])
                $drop = [Collections.Generic.HashSet[int]]::new()
                foreach ($p in $Path) {
                    $i = -1
                    if ($p -match '^\d+$') { $i = [int]$p - 1 }
                    else {
                        $k = Get-FldPathKey $p
                        for ($j = 0; $j -lt $cur.Count; $j++) { if ((Get-FldPathKey $cur[$j]) -eq $k) { $i = $j; break } }
                    }
                    if ($i -lt 0 -or $i -ge $cur.Count) { Write-Warning "세트에 없음: $p"; continue }
                    $null = $drop.Add($i)
                }
                $sets[$Name] = @(for ($j = 0; $j -lt $cur.Count; $j++) { if (-not $drop.Contains($j)) { $cur[$j] } })
                Write-FldSets $sets
                Show-FldSet $Name $sets[$Name]
            }
            'Delete' {
                if (-not $sets.Contains($Name)) { throw "없는 세트입니다: $Name" }
                $old = @($sets[$Name])
                $sets.Remove($Name)
                Write-FldSets $sets
                '세트를 삭제했습니다. 들어 있던 경로:'
                Show-FldSet $Name $old
            }
            'List' {
                if ($Path) { throw '세트 내용은 하나씩 봅니다. 경로를 넣으려면 -Add, 열려면 -List 없이 fld <세트|경로>. (사용법: fld -h)' }
                if ($Name) {
                    if (-not $sets.Contains($Name)) { throw "없는 세트입니다: $Name" }
                    Show-FldSet $Name $sets[$Name]
                }
                elseif (-not $sets.Count) { "저장된 세트가 없습니다. ($global:fld_store_file)" }
                else { foreach ($k in $sets.Keys) { Show-FldSet $k $sets[$k] } }
            }
        }
    }
    catch { Write-Error -Message $_.Exception.Message -ErrorAction Continue }
}

# 세트 이름 Tab 자동완성. 일치하는 세트가 없으면 아무것도 돌려주지 않아 기본 경로 완성으로 넘어간다(-Open에 경로를 쓸 때)
Register-ArgumentCompleter -CommandName fld -ParameterName Name -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    $word = $wordToComplete.Trim("'`"")
    foreach ($k in (Read-FldSets).Keys) {
        if ($k -like "$word*") {
            $text = if ($k -match '\s') { "'$k'" } else { $k }
            [System.Management.Automation.CompletionResult]::new($text, $k, 'ParameterValue', $k)
        }
    }
}

#########################################################
# 탐색기 탭 세트 (fld) 영역 End
#########################################################
