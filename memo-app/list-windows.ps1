$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

Add-Type @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class MemoWindowLister {
  public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

  [StructLayout(LayoutKind.Sequential)]
  public struct Rect { public int Left; public int Top; public int Right; public int Bottom; }

  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);

  public class Info {
    public string Handle;
    public string Title;
    public uint Pid;
    public int Width;
    public int Height;
    public bool Minimized;
  }

  public static List<Info> List() {
    var result = new List<Info>();
    EnumWindows(delegate(IntPtr h, IntPtr p) {
      if (!IsWindowVisible(h)) return true;
      int len = GetWindowTextLength(h);
      if (len < 1) return true;
      var sb = new StringBuilder(len + 1);
      GetWindowText(h, sb, sb.Capacity);
      string title = sb.ToString();
      if (String.IsNullOrWhiteSpace(title)) return true;
      Rect r;
      if (!GetWindowRect(h, out r)) return true;
      int w = r.Right - r.Left, ht = r.Bottom - r.Top;
      if (w < 180 || ht < 100) return true;
      uint pid;
      GetWindowThreadProcessId(h, out pid);
      result.Add(new Info {
        Handle = h.ToInt64().ToString(),
        Title = title,
        Pid = pid,
        Width = w,
        Height = ht,
        Minimized = IsIconic(h)
      });
      return true;
    }, IntPtr.Zero);
    return result;
  }
}
'@

$rows = @()
try {
  foreach ($w in [MemoWindowLister]::List()) {
    $procName = ''
    try { $procName = (Get-Process -Id $w.Pid -ErrorAction Stop).ProcessName } catch { }
    $rows += [pscustomobject]@{
      hwnd      = [string]$w.Handle
      title     = [string]$w.Title
      process   = [string]$procName
      width     = [int]$w.Width
      height    = [int]$w.Height
      minimized = [bool]$w.Minimized
      market    = ([string]$w.Title -match '市场概况|Market Overview|行情概览')
    }
  }
} catch { }

$sorted = @($rows | Sort-Object -Property market -Descending)
ConvertTo-Json -InputObject $sorted -Depth 3 -Compress
