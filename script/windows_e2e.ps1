# End-to-end test of the Windows daemon against a local stand-in for ListenBrainz.
#
#   powershell -File script/windows_e2e.ps1 <listenscrobbler.exe>
#
# FOR DISPOSABLE MACHINES ONLY, such as a CI runner. It points
# api.listenbrainz.org to this computer in the hosts file, trusts a certificate
# made for the occasion, and replaces the stored ListenScrobbler login.
# It needs Windows PowerShell 5.1 (WinRT), Python, and administrator rights.
param([Parameter(Mandatory)][string] $Exe)
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'Refusing to change the hosts file outside CI.' }
$work = Join-Path $env:RUNNER_TEMP 'e2e'
New-Item -ItemType Directory -Force $work | Out-Null
$log = Join-Path $work 'server.log'
$down = Join-Path $work 'down'
$failures = 0
function Check([string] $what, [bool] $ok) {
    if ($ok) { "PASS $what" } else { "FAIL $what"; $script:failures++ }
}
function Listens([string] $title) {
    if (-not (Test-Path $log)) { return @() }
    @(Get-Content $log | ConvertFrom-Json | Where-Object { $_.type -eq 'single' -and $_.title -eq $title })
}

# A server that knows two tokens.
$python = @'
import http.server, json, os, ssl, sys
work = sys.argv[1]
USERS = {"alice-token": "alice", "bob-token": "bob"}
class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, code, value):
        body = json.dumps(value).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def user(self):
        return USERS.get((self.headers.get("Authorization") or "").replace("Token ", ""))
    def log_message(self, *args): pass
    def do_GET(self):
        user = self.user()
        self.reply(200, {"code": 200, "message": "ok", "valid": bool(user), **({"user_name": user} if user else {})})
    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)))
        user = self.user()
        if os.path.exists(os.path.join(work, "down")): return self.reply(503, {"code": 503, "error": "down"})
        if not user: return self.reply(401, {"code": 401, "error": "Invalid authorization token."})
        with open(os.path.join(work, "server.log"), "a") as log:
            for listen in data["payload"]:
                track = listen["track_metadata"]
                log.write(json.dumps({"type": data["listen_type"], "user": user, "at": listen.get("listened_at"),
                    "artist": track["artist_name"], "title": track["track_name"],
                    "player": track.get("additional_info", {}).get("media_player")}) + "\n")
        self.reply(200, {"status": "ok"})
server = http.server.ThreadingHTTPServer(("127.0.0.1", 443), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(os.path.join(work, "cert.pem"), os.path.join(work, "key.pem"))
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
'@
Set-Content -Encoding ASCII (Join-Path $work 'server.py') $python
$openssl = @('C:\Program Files\Git\usr\bin\openssl.exe', 'C:\Program Files\OpenSSL\bin\openssl.exe') |
    Where-Object { Test-Path $_ } | Select-Object -First 1
$ErrorActionPreference = 'Continue'   # openssl reports progress on stderr
& $openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj '/CN=api.listenbrainz.org' `
    -addext 'subjectAltName=DNS:api.listenbrainz.org' `
    -keyout "$work\key.pem" -out "$work\cert.pem" 2>$null
$ErrorActionPreference = 'Stop'
Import-Certificate -FilePath "$work\cert.pem" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Add-Content "$env:SystemRoot\System32\drivers\etc\hosts" "`r`n127.0.0.1 api.listenbrainz.org"
$server = Start-Process python -ArgumentList "`"$work\server.py`"", "`"$work`"" -PassThru -NoNewWindow `
    -RedirectStandardError "$work\server.err"
Start-Sleep 2

# Publishes a session the way a player does, without needing a sound card.
$null = [Windows.Media.Playback.MediaPlayer, Windows.Media.Playback, ContentType = WindowsRuntime]
$null = [Windows.Media.MediaPlaybackStatus, Windows.Media, ContentType = WindowsRuntime]
$player = New-Object Windows.Media.Playback.MediaPlayer
$player.CommandManager.IsEnabled = $false
$controls = $player.SystemMediaTransportControls
$controls.IsEnabled = $true
$controls.IsPlayEnabled = $true
$controls.IsPauseEnabled = $true
function Play([string] $title, [int] $position) {
    $updater = $controls.DisplayUpdater
    $updater.Type = [Windows.Media.MediaPlaybackType]::Music
    $updater.MusicProperties.Artist = 'Artist'
    $updater.MusicProperties.Title = $title
    $updater.MusicProperties.AlbumTitle = 'Album'
    $updater.Update()
    $timeline = New-Object Windows.Media.SystemMediaTransportControlsTimelineProperties
    $timeline.StartTime = [TimeSpan]::Zero
    $timeline.EndTime = [TimeSpan]::FromSeconds(70)
    $timeline.Position = [TimeSpan]::FromSeconds($position)
    $controls.UpdateTimelineProperties($timeline)
    $controls.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Playing
}
$daemons = 0
function StartDaemon {
    $script:daemons++
    $script:daemon = Start-Process $Exe -ArgumentList 'run' -PassThru -NoNewWindow `
        -RedirectStandardOutput "$work\daemon$daemons.log" -RedirectStandardError "$work\daemon$daemons.err"
}
function StopDaemon {
    Stop-Process -Id $daemon.Id -Force
    # Its helper ends when it can no longer write; do not wait for that here.
    Start-Sleep 1
}

try {
    $output = 'alice-token' | & $Exe login
    Check "login through a pipe: $output" ($LASTEXITCODE -eq 0)
    $status = (& $Exe status) -join "`n"
    Check 'a new process knows the account' ($status -match 'account:\s+alice')

    # Threshold: 35 s. 12 s, a pause of 8 s, and the rest.
    StartDaemon
    Start-Sleep 5
    Play 'One' 0
    Start-Sleep 12
    $controls.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Paused
    Start-Sleep 8
    $controls.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Playing
    Start-Sleep 17
    Check 'the pause does not count' (@(Listens 'One').Count -eq 0)
    Start-Sleep 11
    Check 'one listen after the threshold' (@(Listens 'One').Count -eq 1)

    New-Item $down | Out-Null
    Play 'Two' 0
    Start-Sleep 41
    $status = (& $Exe status) -join "`n"
    Check 'a listen waits while the server is down' ($status -match 'queue:\s+1 pending')
    StopDaemon
    $controls.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Stopped
    Remove-Item $down
    'bob-token' | & $Exe login
    StartDaemon; Start-Sleep 6; StopDaemon
    Check 'it is not sent as another account' (@(Listens 'Two').Count -eq 0)
    'alice-token' | & $Exe login
    StartDaemon; Start-Sleep 6; StopDaemon
    $two = @(Listens 'Two')
    Check 'it is sent as the account that heard it' ($two.Count -eq 1 -and $two[0].user -eq 'alice')
    Check 'nothing was sent twice' (@(Listens 'One').Count -eq 1)
} finally {
    '--- server'; Get-Content $log, "$work\server.err" -ErrorAction SilentlyContinue
    1..[Math]::Max(1, $daemons) | ForEach-Object {
        "--- daemon $_"; Get-Content -Encoding UTF8 "$work\daemon$_.log", "$work\daemon$_.err" -ErrorAction SilentlyContinue
    }
    Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
}
"$failures failed"
exit $failures
