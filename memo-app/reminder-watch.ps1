param([switch]$Test)
# Memo system reminder watcher v3
# Reads data/memos.json every 10s and shows a TOP-MOST Windows dialog on due items.
# Even if the browser is closed or you are in another app, the dialog pops on top.
$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Media

if (-not ('MemoWin32' -as [type])) {
  Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class MemoWin32 {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool FlashWindow(IntPtr hWnd, bool bInvert);
}
'@
}

$script:dataPath  = 'D:\memo\memo-app\data\memos.json'
$script:statePath = 'D:\memo\memo-app\data\reminder-state.json'
$script:notified  = @{}
$script:snoozed   = @{}

if (Test-Path $script:statePath) {
  try {
    $raw = Get-Content -Raw -Encoding UTF8 -Path $script:statePath
    if ($raw) {
      $saved = $raw | ConvertFrom-Json
      foreach ($p in $saved.PSObject.Properties) { $script:notified[$p.Name] = $p.Value }
    }
  } catch { }
}

function Save-State {
  try { ($script:notified | ConvertTo-Json -Compress) | Set-Content -Encoding UTF8 -Path $script:statePath } catch { }
}

function Show-Reminder {
  param([string]$Title, [string]$Body)
  $form = New-Object System.Windows.Forms.Form
  $form.Text = '灵感提醒'
  $form.TopMost = $true
  $form.StartPosition = 'CenterScreen'
  $form.Size = New-Object System.Drawing.Size(540, 320)
  $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
  $form.MaximizeBox = $false
  $form.MinimizeBox = $false
  $form.BackColor = [System.Drawing.Color]::FromArgb(250, 247, 242)

  $lblTag = New-Object System.Windows.Forms.Label
  $lblTag.Text = '到点提醒 · 该回头看看这个想法了'
  $lblTag.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10, [System.Drawing.FontStyle]::Regular)
  $lblTag.ForeColor = [System.Drawing.Color]::FromArgb(150, 110, 95)
  $lblTag.Location = New-Object System.Drawing.Point(28, 22)
  $lblTag.Size = New-Object System.Drawing.Size(480, 26)
  $form.Controls.Add($lblTag)

  $lblTitle = New-Object System.Windows.Forms.Label
  $lblTitle.Text = $Title
  $lblTitle.Font = New-Object System.Drawing.Font('Microsoft YaHei', 17, [System.Drawing.FontStyle]::Bold)
  $lblTitle.ForeColor = [System.Drawing.Color]::FromArgb(200, 90, 60)
  $lblTitle.Location = New-Object System.Drawing.Point(28, 52)
  $lblTitle.Size = New-Object System.Drawing.Size(480, 44)
  $form.Controls.Add($lblTitle)

  $lblBody = New-Object System.Windows.Forms.Label
  $lblBody.Text = $Body
  $lblBody.Font = New-Object System.Drawing.Font('Microsoft YaHei', 12)
  $lblBody.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 60)
  $lblBody.Location = New-Object System.Drawing.Point(28, 108)
  $lblBody.Size = New-Object System.Drawing.Size(480, 110)
  $form.Controls.Add($lblBody)

  $btnLater = New-Object System.Windows.Forms.Button
  $btnLater.Text = '稍后 5 分钟'
  $btnLater.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
  $btnLater.Location = New-Object System.Drawing.Point(300, 236)
  $btnLater.Size = New-Object System.Drawing.Size(104, 38)
  $btnLater.DialogResult = [System.Windows.Forms.DialogResult]::Retry
  $form.Controls.Add($btnLater)

  $btnOk = New-Object System.Windows.Forms.Button
  $btnOk.Text = '知道了'
  $btnOk.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10, [System.Drawing.FontStyle]::Bold)
  $btnOk.Location = New-Object System.Drawing.Point(418, 236)
  $btnOk.Size = New-Object System.Drawing.Size(94, 38)
  $btnOk.BackColor = [System.Drawing.Color]::FromArgb(230, 120, 85)
  $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
  $form.Controls.Add($btnOk)

  $form.Add_Shown({
    try {
      $h = $form.Handle
      [MemoWin32]::SetForegroundWindow($h) | Out-Null
      for ($i = 0; $i -lt 8; $i++) {
        [MemoWin32]::FlashWindow($h, $true) | Out-Null
        Start-Sleep -Milliseconds 120
      }
    } catch { }
  })

  try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
  $res = $form.ShowDialog()
  $form.Dispose()
  return $res
}

if ($Test) {
  Show-Reminder -Title '测试提醒' -Body '这是一条系统置顶弹窗测试。能看到这个窗口，说明到点提醒一定会弹在最前面，即使浏览器关掉、你在别的软件里也一样。' | Out-Null
  return
}

while ($true) {
  if (Test-Path $script:dataPath) {
    try { $memos = Get-Content -Raw -Encoding UTF8 -Path $script:dataPath | ConvertFrom-Json } catch { $memos = @() }
    $now = [DateTime]::UtcNow
    foreach ($m in $memos) {
      if ($m.archived -eq $true) { continue }
      if ($m.completedAt) { continue }
      if (-not $m.remindAt) { continue }
      try { $due = [DateTimeOffset]::Parse([string]$m.remindAt).UtcDateTime } catch { continue }
      if ($due -gt $now) { continue }
      if ($due -lt $now.AddHours(-12)) { continue }

      $key = [string]$m.id + '|' + [string]$m.remindAt
      if ($script:notified.ContainsKey($key)) {
        if (-not $script:snoozed.ContainsKey($key)) { continue }
        if ($now -lt $script:snoozed[$key]) { continue }
      }

      $title = [string]$m.title
      $body  = if ($m.content) { [string]$m.content } else { '该回头看看这个灵感了' }
      if ($body.Length -gt 300) { $body = $body.Substring(0, 300) + '...' }

      $res = Show-Reminder -Title $title -Body $body
      if ($res -eq [System.Windows.Forms.DialogResult]::Retry) {
        $script:snoozed[$key] = $now.AddMinutes(5)
      } else {
        $script:notified[$key] = $true
        $script:snoozed.Remove($key)
        Save-State
      }
    }
  }
  Start-Sleep -Seconds 10
}
