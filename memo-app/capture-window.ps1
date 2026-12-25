param(
  [string]$Hwnd = '',
  [string]$TitleHint = '',
  [switch]$FullScreen,
  [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

# 窗口截图：先将目标窗口置前，再用 DWM 可见边界做屏幕拷贝。
# 行情软件的 K 线/资金图多为 GPU 或自绘渲染，PrintWindow 会漏掉这些子图，因此不使用 PrintWindow。
# DWM 可见边界比 GetWindowRect 更贴合真实可视区域，避免多屏 / DPI 缩放下的偏移与空白。
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;

public static class MemoCapture {
  public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

  [StructLayout(LayoutKind.Sequential)]
  public struct Rect { public int Left; public int Top; public int Right; public int Bottom; }

  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out Rect r, int size);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr h);

  public static string Title(IntPtr h) {
    int len = GetWindowTextLength(h);
    if (len < 1) return "";
    var sb = new StringBuilder(len + 1);
    GetWindowText(h, sb, sb.Capacity);
    return sb.ToString();
  }

  public static IntPtr FindByTitle(string hint) {
    IntPtr found = IntPtr.Zero;
    if (String.IsNullOrWhiteSpace(hint)) return found;
    EnumWindows(delegate(IntPtr h, IntPtr p) {
      if (!IsWindowVisible(h)) return true;
      string t = Title(h);
      if (t.IndexOf(hint, StringComparison.OrdinalIgnoreCase) >= 0) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
'@

try { [MemoCapture]::SetProcessDPIAware() | Out-Null } catch { }

function Out-Json([object]$obj) {
  [Console]::Out.WriteLine((ConvertTo-Json -InputObject $obj -Depth 3 -Compress))
}

function Get-VisibleRect([IntPtr]$Handle) {
  $r = New-Object MemoCapture+Rect
  # DWMWA_EXTENDED_FRAME_BOUNDS = 9，返回实际可见边框，多屏与 DPI 缩放下比 GetWindowRect 可靠。
  $hr = [MemoCapture]::DwmGetWindowAttribute($Handle, 9, [ref]$r, 16)
  if ($hr -ne 0) {
    if (-not [MemoCapture]::GetWindowRect($Handle, [ref]$r)) { throw '无法读取窗口位置' }
  }
  return $r
}

try {
  if (-not $OutDir) { $OutDir = Join-Path $PSScriptRoot 'data\screenshots' }
  if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

  $label = ''
  $target = [IntPtr]::Zero
  if ($FullScreen) {
    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $x = [int]$vs.X; $y = [int]$vs.Y; $w = [int]$vs.Width; $h = [int]$vs.Height
    $label = '全屏'
  } else {
    if ($Hwnd -and $Hwnd -ne '0') {
      $target = [IntPtr][long]$Hwnd
    } elseif ($TitleHint) {
      $target = [MemoCapture]::FindByTitle($TitleHint)
    }
    if ($target -eq [IntPtr]::Zero) { throw '未找到匹配的窗口：' + $TitleHint }
    $label = [MemoCapture]::Title($target)
    if ([MemoCapture]::IsIconic($target)) {
      [MemoCapture]::ShowWindow($target, 9) | Out-Null
      Start-Sleep -Milliseconds 350
    }
    # 行情软件用 GPU/自绘渲染图表，PrintWindow 会漏掉子图，必须置前后做屏幕拷贝。
    [MemoCapture]::SetForegroundWindow($target) | Out-Null
    Start-Sleep -Milliseconds 700
    $r = Get-VisibleRect $target
    $x = [int]$r.Left; $y = [int]$r.Top
    $w = [int]($r.Right - $r.Left); $h = [int]($r.Bottom - $r.Top)
  }

  if ($w -lt 1 -or $h -lt 1 -or $w -gt 20000 -or $h -gt 20000) { throw '窗口尺寸异常：' + $w + 'x' + $h }

  $bmp = New-Object System.Drawing.Bitmap($w, $h)
  try {
    $gfx = [System.Drawing.Graphics]::FromImage($bmp)
    try { $gfx.CopyFromScreen($x, $y, 0, 0, (New-Object System.Drawing.Size($w, $h))) }
    finally { $gfx.Dispose() }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $name = 'shot-' + $stamp + '-' + (Get-Random -Maximum 10000) + '.png'
    $full = Join-Path $OutDir $name
    $bmp.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)

    Out-Json ([pscustomobject]@{
      ok         = $true
      file       = $name
      url        = '/data/screenshots/' + $name
      title      = $label
      width      = $w
      height     = $h
      capturedAt = (Get-Date).ToUniversalTime().ToString('o')
    })
  } finally { $bmp.Dispose() }
} catch {
  Out-Json ([pscustomobject]@{ ok = $false; error = [string]$_.Exception.Message })
}
