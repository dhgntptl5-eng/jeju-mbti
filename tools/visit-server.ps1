# 가입·로그인 + 방문 기록 서버 (테스트용, 이 컴퓨터 localhost 에서만 열려요)
#  - 앱 파일을 보여 주고, /config.local.js 로 이 테스트에서만 서버 연결을 켜요 (config.js 는 안 바뀌어요)
#  - 가입·로그인: 아이디 + 비밀번호만 받아요 (이름·전화번호·이메일은 받지 않아요)
#      POST /api/signup {id,pw}  POST /api/login {id,pw}  POST /api/logout  GET /api/me
#      비밀번호는 그대로 저장하지 않아요: PBKDF2-SHA256 (랜덤 소금 16바이트, 120,000번 반복) 해시만 <Data>\users.json 에 저장해요 (되돌릴 수 없음)
#      로그인하면 랜덤 열쇠(토큰)를 줘요. 앱은 요청마다 "Authorization: Bearer 열쇠"를 보내요. 열쇠는 서버 메모리에만 있어서 서버를 다시 켜면 다시 로그인해요
#      로그인 5번 틀리면 그 아이디는 1분 동안 막아요
#  - 기록 (로그인한 사람만): POST /api/visit (위치·QR·사진·완료·취소·조회·찜·후기) · GET /api/visits → <Data>\records\<아이디>.json
#  - 내 추천 기록 (로그인한 사람만, 자기 것만): POST/GET /api/history · GET/DELETE /api/history/<번호> → <Data>\history\<아이디>.json (최대 200개)
#  - GET /api/stats : 모든 사용자 기록을 장소별로 합친 값 (조회·찜·방문·후기 수·평균 만족도·재방문). 아이디는 내보내지 않아요
#  - 서버가 저장하지 않는 것: 이름·전화번호·이메일·좌표·사진·후기 글·비밀번호 원문
#  - <Data> 폴더(users.json·records)는 .gitignore 로 GitHub 에 안 올라가요. 앱 폴더 안에 둬도 이 서버가 내보내지 않아요
# 실행: powershell -File visit-server.ps1 -Root <앱 폴더> -Port 8789 -Data <기록 폴더, 예: 앱폴더\server-data>
param(
  [Parameter(Mandatory = $true)][string]$Root,
  [Parameter(Mandatory = $true)][int]$Port,
  [Parameter(Mandatory = $true)][string]$Data
)
$Root = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\')
New-Item -ItemType Directory -Force -Path $Data | Out-Null
$Data = (Resolve-Path -LiteralPath $Data).Path.TrimEnd('\')
$Rec = Join-Path $Data 'records'; New-Item -ItemType Directory -Force -Path $Rec | Out-Null
$Hist = Join-Path $Data 'history'; New-Item -ItemType Directory -Force -Path $Hist | Out-Null
$UsersFile = Join-Path $Data 'users.json'
$utf8 = New-Object System.Text.UTF8Encoding $false
$mime = @{ '.html' = 'text/html; charset=utf-8'; '.js' = 'application/javascript; charset=utf-8'; '.md' = 'text/markdown; charset=utf-8'
           '.json' = 'application/json; charset=utf-8'; '.css' = 'text/css; charset=utf-8'; '.png' = 'image/png'; '.svg' = 'image/svg+xml'; '.csv' = 'text/csv; charset=utf-8'; '.webmanifest' = 'application/manifest+json' }
$rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
$ITER = 120000

# ── Supabase 저장 (선택) ── <Data>\supabase.json 에 {"url":"https://….supabase.co","key":"비밀 키"} 가 있으면 방문·추천 기록을 Supabase 에 저장해요.
# 비밀 키는 이 파일에만 두고, 앱(브라우저)에는 절대 보내지 않아요. <Data> 폴더는 .gitignore 라서 GitHub 에 안 올라가요.
# 파일이 없거나 키가 비어 있으면 예전처럼 <Data>\records·history 파일에 저장해요. (가입자·비밀번호 해시는 어느 쪽이든 users.json 에만)
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Sb = $false; $SbUrl = ''; $SbKey = ''
$sbf = Join-Path $Data 'supabase.json'
if (Test-Path -LiteralPath $sbf) {
  try { $sc = [IO.File]::ReadAllText($sbf, $utf8) | ConvertFrom-Json; $SbUrl = ([string]$sc.url).TrimEnd('/'); $SbKey = ([string]$sc.key).Trim()
        if ($SbUrl -match '^https://[a-z0-9]+\.supabase\.co$' -and $SbKey.Length -ge 30 -and $SbKey -notmatch '^여기') { $Sb = $true } } catch {}
}
function SbReq([string]$method, [string]$pathq, $body, [string]$prefer) {
  $h = @{ apikey = $SbKey }; if ($SbKey -notlike 'sb_*') { $h['Authorization'] = "Bearer $SbKey" }   # 새 형식 키(sb_secret_…)는 apikey 칸에만 넣어요
  if ($prefer) { $h['Prefer'] = $prefer }
  $a = @{ Uri = "$SbUrl/rest/v1/$pathq"; Method = $method; Headers = $h; UseBasicParsing = $true; UserAgent = 'jeju-mbti-server/1.0'; TimeoutSec = 15 }
  if ($null -ne $body) { $a['Body'] = $utf8.GetBytes(($body | ConvertTo-Json -Depth 8 -Compress)); $a['ContentType'] = 'application/json; charset=utf-8' }
  $r = Invoke-WebRequest @a
  $t = $utf8.GetString($r.RawContentStream.ToArray()); if (-not $t) { return $null }; $o = $t | ConvertFrom-Json; foreach ($i in $o) { $i }   # 목록은 한 줄씩 풀어서 돌려줘요 (PowerShell 5 는 목록을 한 덩어리로 줘요)
}
$sessions = @{}   # 열쇠 -> @{ id; until }
$fails = @{}      # 아이디 -> @{ n; until }

function Send($res, [int]$code, [string]$type, [byte[]]$bytes) {
  $res.StatusCode = $code; $res.ContentType = $type; $res.ContentLength64 = $bytes.Length
  $res.OutputStream.Write($bytes, 0, $bytes.Length); $res.OutputStream.Close()
}
function SendJson($res, [int]$code, $obj) { Send $res $code $mime['.json'] ($utf8.GetBytes(($obj | ConvertTo-Json -Depth 6 -Compress))) }
function ReadBody($req, [int]$max) {
  $b = (New-Object System.IO.StreamReader($req.InputStream, $utf8)).ReadToEnd()
  if ($b.Length -gt $max) { return $null }
  try { return ($b | ConvertFrom-Json) } catch { return $null }
}
function RandBytes([int]$n) { $b = New-Object byte[] $n; $rng.GetBytes($b); return $b }
function NewToken() { return ([Convert]::ToBase64String((RandBytes 32))).Replace('+', '-').Replace('/', '_').TrimEnd('=') }
function HashPw([string]$pw, [byte[]]$salt, [int]$iter) {   # PBKDF2-SHA256, 32바이트
  $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pw, $salt, $iter, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
  try { return $kdf.GetBytes(32) } finally { $kdf.Dispose() }
}
function SameBytes([byte[]]$a, [byte[]]$b) {   # 걸린 시간으로 비밀번호를 짐작하지 못하게 끝까지 비교해요
  if ($a.Length -ne $b.Length) { return $false }
  $d = 0; for ($i = 0; $i -lt $a.Length; $i++) { $d = $d -bor ($a[$i] -bxor $b[$i]) }; return ($d -eq 0)
}
function LoadUsers() {
  $out = @{}
  if (Test-Path -LiteralPath $UsersFile) { $o = [IO.File]::ReadAllText($UsersFile, $utf8) | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $out[$p.Name] = $p.Value } }
  return $out
}
function SaveUsers($u) { $tmp = "$UsersFile.tmp"; [IO.File]::WriteAllText($tmp, ($u | ConvertTo-Json -Depth 4), $utf8); Move-Item -LiteralPath $tmp -Destination $UsersFile -Force }
function WhoIs($req) {   # 열쇠가 맞으면 아이디, 아니면 $null
  $h = [string]$req.Headers['Authorization']; if ($h -notmatch '^Bearer ([A-Za-z0-9_-]{20,64})$') { return $null }
  $s = $sessions[$Matches[1]]; if (-not $s -or $s.until -lt [DateTime]::UtcNow) { return $null }; return $s.id
}
function LoadRec([string]$id) {   # Supabase 또는 파일 -> 해시테이블 {장소: {...}}
  $out = @{}
  if ($Sb) {
    foreach ($row in @(SbReq 'GET' "visit_records?user_id=eq.$id&select=place,data")) { if (-not $row) { continue }; $h = @{}; foreach ($k in $row.data.PSObject.Properties) { $h[$k.Name] = $k.Value }; $out[$row.place] = $h }
    return $out
  }
  $f = Join-Path $Rec "$id.json"
  if (Test-Path -LiteralPath $f) {
    $o = [IO.File]::ReadAllText($f, $utf8) | ConvertFrom-Json
    foreach ($pl in $o.PSObject.Properties) { $h = @{}; foreach ($k in $pl.Value.PSObject.Properties) { $h[$k.Name] = $k.Value }; $out[$pl.Name] = $h }
  }
  return $out
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Output "Server ready: http://localhost:$Port/  (root=$Root, data=$Data)"
while ($listener.IsListening) {
  $ctx = $listener.GetContext(); $req = $ctx.Request; $res = $ctx.Response
  try {
    $path = [System.Uri]::UnescapeDataString($req.Url.AbsolutePath)
    $now = [int64]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    if ($path -eq '/config.local.js') { Send $res 200 $mime['.js'] ($utf8.GetBytes('window.VISIT_API = "/api";')); continue }

    # ── 가입 · 로그인 ──
    if (($path -eq '/api/signup' -or $path -eq '/api/login') -and $req.HttpMethod -eq 'POST') {
      $j = ReadBody $req 500; if (-not $j) { SendJson $res 400 @{ ok = $false; error = 'bad request' }; continue }
      $id = ([string]$j.id).Trim().ToLower(); $pw = [string]$j.pw
      if ($id -notmatch '^[a-z0-9_]{4,20}$') { SendJson $res 400 @{ ok = $false; error = 'bad id' }; continue }
      if ($pw.Length -lt 8 -or $pw.Length -gt 64) { SendJson $res 400 @{ ok = $false; error = 'bad pw' }; continue }
      $users = LoadUsers
      if ($path -eq '/api/signup') {
        if ($users.ContainsKey($id)) { SendJson $res 409 @{ ok = $false; error = 'taken' }; continue }
        $salt = RandBytes 16
        $users[$id] = [ordered]@{ alg = 'PBKDF2-SHA256'; iter = $ITER; salt = [Convert]::ToBase64String($salt); hash = [Convert]::ToBase64String((HashPw $pw $salt $ITER)); created = $now }
        SaveUsers $users
      } else {
        $f = $fails[$id]; if ($f -and $f.until -gt [DateTime]::UtcNow) { SendJson $res 429 @{ ok = $false; error = 'locked' }; continue }
        $u = $users[$id]; $ok = $false
        if ($u) { $ok = SameBytes (HashPw $pw ([Convert]::FromBase64String($u.salt)) ([int]$u.iter)) ([Convert]::FromBase64String($u.hash)) }
        else { [void](HashPw $pw (RandBytes 16) $ITER) }   # 없는 아이디도 같은 시간이 걸리게
        if (-not $ok) {
          $n = $(if ($f) { $f.n + 1 } else { 1 }); $fails[$id] = @{ n = $n; until = $(if ($n -ge 5) { [DateTime]::UtcNow.AddMinutes(1) } else { [DateTime]::MinValue }) }
          if ($n -ge 5) { $fails[$id].n = 0 }
          SendJson $res 401 @{ ok = $false; error = 'wrong' }; continue
        }
        $fails.Remove($id)
      }
      $tok = NewToken; $sessions[$tok] = @{ id = $id; until = [DateTime]::UtcNow.AddDays(7) }
      SendJson $res 200 @{ ok = $true; id = $id; token = $tok }; continue
    }
    if ($path -eq '/api/logout' -and $req.HttpMethod -eq 'POST') {
      $h = [string]$req.Headers['Authorization']; if ($h -match '^Bearer ([A-Za-z0-9_-]{20,64})$') { $sessions.Remove($Matches[1]) }
      SendJson $res 200 @{ ok = $true }; continue
    }
    if ($path -eq '/api/me' -and $req.HttpMethod -eq 'GET') {
      $who = WhoIs $req; if (-not $who) { SendJson $res 401 @{ ok = $false; error = 'login' }; continue }
      SendJson $res 200 @{ ok = $true; id = $who }; continue
    }

    # ── 기록 (로그인한 사람만) ──
    if ($path -eq '/api/visit' -and $req.HttpMethod -eq 'POST') {
      $who = WhoIs $req; if (-not $who) { SendJson $res 401 @{ ok = $false; error = 'login' }; continue }
      $j = ReadBody $req 2000; if (-not $j) { SendJson $res 400 @{ ok = $false; error = 'bad request' }; continue }
      $place = [string]$j.place; $kind = [string]$j.kind
      if ($place.Length -lt 1 -or $place.Length -gt 60) { SendJson $res 400 @{ ok = $false; error = 'bad place' }; continue }
      $all = LoadRec $who; if (-not $all.ContainsKey($place)) { $all[$place] = @{} }; $v = $all[$place]
      $fail = $null   # (switch 안의 continue 는 바깥 반복이 아니라 switch 를 끝내서, 실패는 변수로 알려요)
      switch ($kind) {
        'gps' {
          $d = 0.0
          if (-not [double]::TryParse([string]$j.dKm, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d) -or $d -lt 0 -or $d -gt 2) { $fail = @(422, 'too far') }
          else { $v['gps'] = $now; $v['gpsKm'] = [math]::Round($d, 2) }
        }
        'qr' { if ([string]$j.qr -ne "jeju-mbti:visit:$place") { $fail = @(422, 'wrong qr') } else { $v['qr'] = $now } }
        'photo' { $v['photo'] = $now }
        'done' { $v['done'] = $now; $v['how'] = @(@('gps', 'qr', 'photo') | Where-Object { $v.ContainsKey($_) }); if ([string]$j.mbti -match '^([EI][SN][TF][JP]|여행 취향)$' -and $v['how'].Count) { $v['mbti'] = [string]$j.mbti } }
        'undo' { $v.Remove('done'); $v.Remove('how'); $v.Remove('mbti') }
        'view' { $v['views'] = [int]$v['views'] + 1 }
        'fav' { $v['fav'] = $now }
        'unfav' { $v.Remove('fav') }
        'review' {
          $rt = 0; [void][int]::TryParse([string]$j.rate, [ref]$rt); $ag = [string]$j.again
          if ($rt -lt 0 -or $rt -gt 5 -or ($ag -notin @('', 'yes', 'no'))) { $fail = @(422, 'bad review') }
          else { if ($rt) { $v['rate'] = $rt } else { $v.Remove('rate') }; if ($ag) { $v['again'] = $ag } else { $v.Remove('again') } }
        }
        default { $fail = @(400, 'bad kind') }
      }
      if ($fail) { SendJson $res $fail[0] @{ ok = $false; error = $fail[1] }; continue }
      if ($Sb) { [void](SbReq 'POST' 'visit_records?on_conflict=user_id,place' @{ user_id = $who; place = $place; data = $v; updated_at = (Get-Date).ToUniversalTime().ToString('o') } 'resolution=merge-duplicates,return=minimal') }
      else { [IO.File]::WriteAllText((Join-Path $Rec "$who.json"), ($all | ConvertTo-Json -Depth 6), $utf8) }
      SendJson $res 200 @{ ok = $true; visit = $v }; continue
    }
    if ($path -eq '/api/visits' -and $req.HttpMethod -eq 'GET') {
      $who = WhoIs $req; if (-not $who) { SendJson $res 401 @{ ok = $false; error = 'login' }; continue }
      SendJson $res 200 @{ ok = $true; visits = (LoadRec $who) }; continue
    }
    if ($path -eq '/api/stats' -and $req.HttpMethod -eq 'GET') {   # 모든 사용자 기록을 장소별로 합쳐요 (아이디는 내보내지 않아요)
      $agg = @{}
      $sources = @()   # 한 사람의 기록 = {장소: 값} 한 묶음
      if ($Sb) {
        $byUser = @{}
        foreach ($row in @(SbReq 'GET' 'visit_records?select=user_id,place,data&limit=10000')) { if (-not $row) { continue }; if (-not $byUser.ContainsKey($row.user_id)) { $byUser[$row.user_id] = New-Object PSObject }; $byUser[$row.user_id] | Add-Member -NotePropertyName $row.place -NotePropertyValue $row.data -Force }
        $sources = @($byUser.Values)
      } else {
        foreach ($fi in (Get-ChildItem -LiteralPath $Rec -Filter '*.json' -File)) { try { $sources += , ([IO.File]::ReadAllText($fi.FullName, $utf8) | ConvertFrom-Json) } catch {} }
      }
      foreach ($o in $sources) {
        foreach ($pl in $o.PSObject.Properties) {
          $s = $pl.Value; if (-not $agg.ContainsKey($pl.Name)) { $agg[$pl.Name] = @{ views = 0; favs = 0; visits = 0; reviews = 0; rsum = 0; again_yes = 0; again_no = 0 } }; $a = $agg[$pl.Name]
          if ($s.views) { $a.views += [int]$s.views }; if ($s.fav) { $a.favs++ }; if ($s.done) { $a.visits++ }
          if ($s.rate) { $a.reviews++; $a.rsum += [int]$s.rate }; if ($s.again -eq 'yes') { $a.again_yes++ } elseif ($s.again -eq 'no') { $a.again_no++ }
        }
      }
      $out = @{}; foreach ($k in $agg.Keys) { $a = $agg[$k]; $out[$k] = @{ views = $a.views; favs = $a.favs; visits = $a.visits; reviews = $a.reviews; avg = $(if ($a.reviews) { [math]::Round($a.rsum / $a.reviews, 1) } else { 0 }); again_yes = $a.again_yes; again_no = $a.again_no } }
      SendJson $res 200 @{ ok = $true; places = $out }; continue
    }

    # ── 내 추천 기록 (로그인한 사람만, 자기 것만) → <Data>\history\<아이디>.json ──
    #  POST /api/history (저장) · GET /api/history (목록) · GET /api/history/<번호> (하나) · DELETE /api/history/<번호> (지우기)
    #  누구 기록인지는 로그인 열쇠로만 정해요 (앱이 보낸 아이디는 믿지 않아요)
    if ($path -match '^/api/history(/([a-z0-9]{12}))?$') {
      $hid = $Matches[2]
      $who = WhoIs $req; if (-not $who) { SendJson $res 401 @{ ok = $false; error = 'login' }; continue }
      $hf = Join-Path $Hist "$who.json"
      if ($Sb) {   # Supabase 에 저장: 모든 요청이 user_id=내 아이디 로만 읽고 지워요 (아이디는 로그인 열쇠에서 나와요)
        if (-not $hid -and $req.HttpMethod -eq 'GET') { SendJson $res 200 @{ ok = $true; items = @(@(SbReq 'GET' "recommendation_history?user_id=eq.$who&select=item&order=at.desc&limit=200") | Where-Object { $_ } | ForEach-Object { $_.item }) }; continue }
        if ($hid -and $req.HttpMethod -eq 'GET') {
          $r = @(SbReq 'GET' "recommendation_history?id=eq.$hid&user_id=eq.$who&select=item" | Where-Object { $_ })
          if (-not $r.Count) { SendJson $res 404 @{ ok = $false; error = 'not found' }; continue }
          SendJson $res 200 @{ ok = $true; item = $r[0].item }; continue
        }
        if ($hid -and $req.HttpMethod -eq 'DELETE') {
          $r = @(SbReq 'DELETE' "recommendation_history?id=eq.$hid&user_id=eq.$who" $null 'return=representation' | Where-Object { $_ })
          if (-not $r.Count) { SendJson $res 404 @{ ok = $false; error = 'not found' }; continue }
          SendJson $res 200 @{ ok = $true }; continue
        }
        if (-not $hid -and $req.HttpMethod -eq 'POST') {
          $j = ReadBody $req 16000; if (-not $j) { SendJson $res 400 @{ ok = $false; error = 'bad request' }; continue }
          $kind = [string]$j.kind
          if ($kind -notin @('chat_course', 'chat_answer', 'basic', 'taste', 'ai', 'day_course')) { SendJson $res 400 @{ ok = $false; error = 'bad kind' }; continue }
          function Cut2($s, [int]$n) { if ($null -eq $s) { return $null }; $t = ([string]$s).Trim(); if (-not $t) { return $null }; if ($t.Length -gt $n) { $t = $t.Substring(0, $n) }; return $t }
          $c = $j.conditions; $places = @(); $k = 0
          foreach ($p in @($j.places)) { if (-not $p) { continue }; $k++; if ($k -gt 25) { break }
            $nm = Cut2 $p.name 60; if (-not $nm) { continue }
            $places += [ordered]@{ order = $k; name = $nm; category = (Cut2 $p.category 20); reason = (Cut2 $p.reason 120) } }
          $idc = -join ((RandBytes 12) | ForEach-Object { 'abcdefghijklmnopqrstuvwxyz0123456789'[$_ % 36] })
          $item = [ordered]@{ id = $idc; at = $now; kind = $kind
            conditions = [ordered]@{ transport = (Cut2 $c.transport 40); time = (Cut2 $c.time 40); with = (Cut2 $c.with 40); type = (Cut2 $c.type 80); area = (Cut2 $c.area 40); etc = (Cut2 $c.etc 80) }
            question = (Cut2 $j.question 200); answer = (Cut2 $j.answer 800); places = @($places) }
          [void](SbReq 'POST' 'recommendation_history' @{ id = $idc; user_id = $who; at = $now; item = $item } 'return=minimal')
          $old = @(@(SbReq 'GET' "recommendation_history?user_id=eq.$who&select=id&order=at.desc&offset=200") | Where-Object { $_ })   # 한 사람에 최대 200개
          if ($old.Count) { [void](SbReq 'DELETE' ("recommendation_history?user_id=eq.$who&id=in.(" + (($old | ForEach-Object { $_.id }) -join ',') + ')')) }
          SendJson $res 200 @{ ok = $true; id = $idc; at = $now }; continue
        }
        SendJson $res 405 @{ ok = $false; error = 'method' }; continue
      }
      $items = @(); if (Test-Path -LiteralPath $hf) { $items = @(([IO.File]::ReadAllText($hf, $utf8) | ConvertFrom-Json).items) }
      if (-not $hid -and $req.HttpMethod -eq 'GET') { SendJson $res 200 @{ ok = $true; items = @($items) }; continue }
      if ($hid -and $req.HttpMethod -eq 'GET') {
        $it = $items | Where-Object { $_.id -eq $hid } | Select-Object -First 1
        if (-not $it) { SendJson $res 404 @{ ok = $false; error = 'not found' }; continue }
        SendJson $res 200 @{ ok = $true; item = $it }; continue
      }
      if ($hid -and $req.HttpMethod -eq 'DELETE') {
        $left = @($items | Where-Object { $_.id -ne $hid })
        if ($left.Count -eq $items.Count) { SendJson $res 404 @{ ok = $false; error = 'not found' }; continue }
        [IO.File]::WriteAllText($hf, (@{ items = $left } | ConvertTo-Json -Depth 6), $utf8)
        SendJson $res 200 @{ ok = $true }; continue
      }
      if (-not $hid -and $req.HttpMethod -eq 'POST') {
        $j = ReadBody $req 16000; if (-not $j) { SendJson $res 400 @{ ok = $false; error = 'bad request' }; continue }
        $kind = [string]$j.kind
        if ($kind -notin @('chat_course', 'chat_answer', 'basic', 'taste', 'ai', 'day_course')) { SendJson $res 400 @{ ok = $false; error = 'bad kind' }; continue }
        function Cut($s, [int]$n) { if ($null -eq $s) { return $null }; $t = ([string]$s).Trim(); if (-not $t) { return $null }; if ($t.Length -gt $n) { $t = $t.Substring(0, $n) }; return $t }
        $c = $j.conditions
        $places = @(); $k = 0
        foreach ($p in @($j.places)) { if (-not $p) { continue }; $k++; if ($k -gt 25) { break }
          $nm = Cut $p.name 60; if (-not $nm) { continue }
          $places += [ordered]@{ order = $k; name = $nm; category = (Cut $p.category 20); reason = (Cut $p.reason 120) } }
        $idc = -join ((RandBytes 12) | ForEach-Object { 'abcdefghijklmnopqrstuvwxyz0123456789'[$_ % 36] })
        $item = [ordered]@{ id = $idc; at = $now; kind = $kind
          conditions = [ordered]@{ transport = (Cut $c.transport 40); time = (Cut $c.time 40); with = (Cut $c.with 40); type = (Cut $c.type 80); area = (Cut $c.area 40); etc = (Cut $c.etc 80) }
          question = (Cut $j.question 200); answer = (Cut $j.answer 800); places = @($places) }
        $all = @($item) + @($items | Select-Object -First 199)   # 최신이 앞, 한 사람에 최대 200개
        [IO.File]::WriteAllText($hf, (@{ items = $all } | ConvertTo-Json -Depth 6), $utf8)
        SendJson $res 200 @{ ok = $true; id = $idc; at = $now }; continue
      }
      SendJson $res 405 @{ ok = $false; error = 'method' }; continue
    }

    # ── 앱 파일 ──
    if ($path -eq '/') { $path = '/index.html' }
    $rel = $path.TrimStart('/').Replace('/', '\')
    $full = [IO.Path]::GetFullPath((Join-Path $Root $rel))
    $blocked = ($rel -match '(^|\\)(\.git|node_modules|visits-data|server-data|tools)(\\|$)') -or ($rel -match '(^|\\)\.env') -or ($rel -match '(key|secret)[^\\]*$') -or ($rel -match '\.(pem|key)$') -or ($rel -match '(^|\\)users\.json$') -or $full.StartsWith($Data + '\')
    if (-not $full.StartsWith($Root + '\') -or $blocked -or -not (Test-Path -LiteralPath $full -PathType Leaf)) { Send $res 404 'text/plain; charset=utf-8' ($utf8.GetBytes('not found')); continue }
    $ext = [IO.Path]::GetExtension($full).ToLower(); $type = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { 'application/octet-stream' }
    Send $res 200 $type ([IO.File]::ReadAllBytes($full))
  } catch { try { Send $res 500 'text/plain; charset=utf-8' ($utf8.GetBytes('server error')) } catch {} }
}
