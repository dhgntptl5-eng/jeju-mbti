# 한국관광공사 TourAPI(공공데이터포털, 무료)에서 제주 장소를 받아 places.js 로 만드는 스크립트
# 사용법: 같은 폴더에 tourapi-key.txt 파일을 만들고 발급받은 인증키를 한 줄로 붙여넣은 뒤
#        powershell -ExecutionPolicy Bypass -File build-places.ps1
param(
  [string]$KeyFile = "$PSScriptRoot\tourapi-key.txt",
  [string]$Out = "$PSScriptRoot\places.js",
  [int]$Total = 1000
)
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not (Test-Path $KeyFile)) { throw "tourapi-key.txt 파일이 없어요. 인증키를 한 줄로 넣어 주세요." }
$raw = (Get-Content $KeyFile -Raw).Trim()
$key = if ($raw -match '%') { $raw } else { [uri]::EscapeDataString($raw) }

# 서비스 버전/지역 파라미터 조합을 차례로 시도해 되는 것을 사용
$variants = @(
  @{ base = "https://apis.data.go.kr/B551011/KorService2/areaBasedList2"; extra = "&lDongRegnCd=50" },
  @{ base = "https://apis.data.go.kr/B551011/KorService2/areaBasedList2"; extra = "&areaCode=39" },
  @{ base = "https://apis.data.go.kr/B551011/KorService1/areaBasedList1"; extra = "&areaCode=39" }
)
function Get-Items($v, $type, $page, $rows) {
  $url = "$($v.base)?serviceKey=$key&MobileOS=ETC&MobileApp=JejuMBTI&_type=json&contentTypeId=$type&numOfRows=$rows&pageNo=$page$($v.extra)"
  $res = Invoke-RestMethod -Uri $url -TimeoutSec 30
  $items = $res.response.body.items
  if (-not $items -or -not $items.item) { return @() }
  return @($items.item)
}
$chosen = $null
foreach ($v in $variants) {
  try { $t = Get-Items $v 39 1 5; if ($t.Count -gt 0) { $chosen = $v; break } } catch { Write-Host "시도 실패: $($v.base) $($v.extra) - $($_.Exception.Message)" }
}
if (-not $chosen) { throw "TourAPI 응답을 받지 못했어요. 인증키(활성화까지 1~2시간 걸릴 수 있음)와 '한국관광공사 국문 관광정보 서비스' 신청 여부를 확인해 주세요." }
Write-Host "사용하는 API: $($chosen.base) $($chosen.extra)"

# 성향 글자(E/I,S/N,T/F,J/P)를 이름·분류 키워드로 붙이는 단순 규칙 (참고용, 과학적 근거 없음)
function Get-Traits($cat, $text) {
  $t = ""
  switch ($cat) {
    "food"    { if ($text -match '국수|국밥|해장|갈비|흑돼지|구이|횟집|해물|정식|백반|전문|식당') { $t += "T" }
                if ($text -match '시장|흑돼지|고기|횟집|술|포차') { $t += "E" } elseif ($text -match '한옥|정원|조용') { $t += "I" }
                if ($text -match '노포|전통|본점|원조') { $t += "S" }
                if ($text -match '분식|김밥|간편') { $t += "P" } }
    "cafe"    { $t += "F"; if ($text -match '바다|오션|뷰|해변|전망') { $t += "E" } elseif ($text -match '책|북|정원|숲|한옥|조용') { $t += "I" }
                if ($text -match '감성|갤러리|아트|디저트|베이커리|브런치') { $t += "N" } else { $t += "S" } }
    "spot"    { if ($text -match '오름|숲|휴양림|곶자왈|수목원|공원|올레|산책|자연|동굴') { $t += "NI" } elseif ($text -match '해수욕장|해변|폭포|전망|일출|해안|포구') { $t += "SE" } elseif ($text -match '박물관|미술관|전시|갤러리|뮤지엄') { $t += "NI" } else { $t += "SE" }
                if ($text -match '체험|테마파크|랜드|농장|목장') { $t += "P" } else { $t += "J" } }
    "stay"    { if ($text -match '게스트하우스|호스텔|리조트|호텔|풀빌라') { $t += "E" } else { $t += "I" }
                if ($text -match '독채|펜션|스테이|민박|한옥') { $t += "F" } else { $t += "T" }
                if ($text -match '리조트|호텔') { $t += "J" } else { $t += "P" } }
    "leisure" { if ($text -match '서핑|카트|ATV|패러|스쿠버|다이빙|래프팅|제트|보트') { $t += "EP" } elseif ($text -match '승마|낚시|트레킹|등반|골프|자전거') { $t += "SJ" } else { $t += "P" }
                if ($text -match '카약|스노클|요가|명상') { $t += "I" } } }
  return $t
}
$emoji = @{ food = "🍴"; cafe = "☕"; spot = "🏞️"; stay = "🏡"; leisure = "🏄" }
$types = @(@{ id = 39; quota = [int]($Total * 0.40) }, @{ id = 12; quota = [int]($Total * 0.30) }, @{ id = 32; quota = [int]($Total * 0.15) }, @{ id = 28; quota = [int]($Total * 0.10) }, @{ id = 14; quota = [int]($Total * 0.05) })

$places = New-Object System.Collections.Generic.List[object]
$seen = @{}
foreach ($ty in $types) {
  $all = @(); $page = 1
  while ($true) {
    $items = Get-Items $chosen $ty.id $page 500
    if ($items.Count -eq 0) { break }
    $all += $items; if ($items.Count -lt 500) { break }; $page++
  }
  Write-Host "contentTypeId $($ty.id): $($all.Count)건 수신"
  # 사진 있는 곳을 먼저, 좌표 없는 곳은 제외
  $sorted = $all | Where-Object { $_.mapx -and $_.mapy -and $_.title } | Sort-Object { if ($_.firstimage) { 0 } else { 1 } }
  $n = 0
  foreach ($it in $sorted) {
    if ($n -ge $ty.quota) { break }
    $title = ($it.title -replace '\s*\(.*?\)\s*$', '').Trim()
    if ($seen.ContainsKey($title)) { continue }; $seen[$title] = 1
    $text = "$($it.title) $($it.cat3)"
    $cat = switch ($ty.id) { 39 { if ($it.cat3 -eq 'A05020900' -or $it.title -match '카페|커피|베이커리|디저트|티룸') { 'cafe' } else { 'food' } } 12 { 'spot' } 14 { 'spot' } 32 { 'stay' } 28 { 'leisure' } }
    $addr = ($it.addr1 -replace '^제주특별자치도\s*', '')
    $area = (($addr -split '\s+')[0..1] -join ' ')
    $img = if ($it.firstimage) { ($it.firstimage -replace '^http://', 'https://') } else { "" }
    $places.Add([ordered]@{ n = $title; c = $cat; a = $area; lat = [math]::Round([double]$it.mapy, 5); lng = [math]::Round([double]$it.mapx, 5);
      t = (Get-Traits $cat $text); w = $addr; s = "한국관광공사 TourAPI"; kw = $title; img = $img })
    $n++
  }
}
$json = $places | ConvertTo-Json -Depth 4 -Compress
$js = "window.PLACES = $json;"
[IO.File]::WriteAllText($Out, $js, (New-Object System.Text.UTF8Encoding($false)))
$withImg = ($places | Where-Object { $_.img }).Count
Write-Host "완료: $($places.Count)곳 (사진 있는 곳 $withImg) → $Out"
