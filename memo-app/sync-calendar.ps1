$ErrorActionPreference = 'Stop'

$dataPath = 'D:\memo\memo-app\data\memos.json'
$icsPath  = 'D:\memo\memo-app\data\灵感提醒.ics'

function Esc([string]$s) {
  if (-not $s) { return '' }
  return $s.Replace('\', '\\').Replace(';', '\;').Replace(',', '\,').Replace("`r", '').Replace("`n", '\n')
}
function IcsDate([datetime]$d) { return $d.ToUniversalTime().ToString('yyyyMMddTHHmmssZ') }

$lines = @(
  'BEGIN:VCALENDAR',
  'VERSION:2.0',
  'PRODID:-//IdeaMemo//CN',
  'CALSCALE:GREGORIAN',
  'X-WR-CALNAME:拾光备忘录提醒'
)

if (Test-Path $dataPath) {
  try {
    $memos = Get-Content -Raw -Encoding UTF8 -Path $dataPath | ConvertFrom-Json
    foreach ($m in $memos) {
      if ($m.archived -eq $true) { continue }
      if ($m.completedAt) { continue }
      if (-not $m.remindAt) { continue }

      try { $start = [DateTimeOffset]::Parse([string]$m.remindAt).UtcDateTime } catch { continue }
      $end = $start.AddMinutes(15)
      $title = [string]$m.title
      $body = if ($m.content) { [string]$m.content } else { '来自拾光备忘录的灵感提醒' }

      $lines += 'BEGIN:VEVENT'
      $lines += ('UID:' + [string]$m.id + '@idea-memo')
      $lines += ('DTSTAMP:' + (IcsDate (Get-Date)))
      $lines += ('DTSTART:' + (IcsDate $start))
      $lines += ('DTEND:' + (IcsDate $end))
      $lines += ('SUMMARY:' + (Esc $title))
      $lines += ('DESCRIPTION:' + (Esc $body))

      $repeat = [string]$m.repeat
      if ($repeat -eq 'daily') { $lines += 'RRULE:FREQ=DAILY' }
      elseif ($repeat -eq 'weekly') { $lines += 'RRULE:FREQ=WEEKLY' }

      $lines += 'BEGIN:VALARM'
      $lines += 'TRIGGER:-PT0M'
      $lines += 'ACTION:DISPLAY'
      $lines += ('DESCRIPTION:' + (Esc $title))
      $lines += 'END:VALARM'
      $lines += 'END:VEVENT'
    }
  } catch { }
}

$lines += 'END:VCALENDAR'
[System.IO.File]::WriteAllLines($icsPath, $lines, (New-Object System.Text.UTF8Encoding($false)))
Write-Output ('Calendar synced: ' + $icsPath)
