# OurPort: which threads of the running game use the CPU, over -Seconds. A thread near 100 % of one core is
# what holds the frame when the card is not busy. Names are the ones larp gives its threads (SetThreadDescription).
#   powershell -File tools\thread-cpu.ps1 -Seconds 10
param([int]$Seconds = 10, [int]$Top = 15)
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class ThreadNames {
    [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern int GetThreadDescription(IntPtr h, out IntPtr text);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
    public static string Name(int id) {
        IntPtr h = OpenThread(0x1000 /* QUERY_LIMITED_INFORMATION */, false, (uint)id);
        if (h == IntPtr.Zero) return "";
        try {
            IntPtr p; if (GetThreadDescription(h, out p) < 0 || p == IntPtr.Zero) return "";
            string s = Marshal.PtrToStringUni(p); LocalFree(p); return s;
        } finally { CloseHandle(h); }
    }
}
'@
$game = Get-Process larp -ErrorAction Stop | Select-Object -First 1
function Read-Times { $game.Refresh(); $t = @{}; foreach ($th in $game.Threads) { try { $t[$th.Id] = $th.TotalProcessorTime.TotalMilliseconds } catch {} }; $t }
$a = Read-Times; $began = Get-Date
Start-Sleep -Seconds $Seconds
$b = Read-Times; $ms = ((Get-Date) - $began).TotalMilliseconds
$rows = foreach ($id in $b.Keys) {
    $d = $b[$id] - $(if ($a.ContainsKey($id)) { $a[$id] } else { 0 })
    if ($d -gt 0) { [pscustomobject]@{ core_pct = [math]::Round(100 * $d / $ms, 1); id = $id; name = [ThreadNames]::Name($id) } }
}
"{0} over {1:n1} s: {2:n0} % of one core in all ({3} threads busy); window: {4}" -f $game.ProcessName, ($ms / 1000), (($rows | Measure-Object core_pct -Sum).Sum), @($rows).Count, $game.MainWindowTitle
$rows | Sort-Object core_pct -Descending | Select-Object -First $Top | Format-Table -AutoSize | Out-String -Width 160
