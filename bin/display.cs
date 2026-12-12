// Display refresh switching for launch.ps1 (compiled by Add-Type). A mode set with CDS_FULLSCREEN is temporary:
// Windows puts the saved mode back when this process ends, and Restore() puts it back at once.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class LarpDisplay {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields;
        public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettings(ref DEVMODE dm, int flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettings(IntPtr dm, int flags);

    const int ENUM_CURRENT_SETTINGS = -1, DM_DISPLAYFREQUENCY = 0x400000, CDS_FULLSCREEN = 4;

    static DEVMODE New() { var d = new DEVMODE(); d.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE)); return d; }

    public static DEVMODE Current() { var d = New(); EnumDisplaySettings(null, ENUM_CURRENT_SETTINGS, ref d); return d; }

    // The refresh rates of the primary display at its current size and colour depth.
    public static int[] Rates() {
        var cur = Current(); var set = new SortedSet<int>();
        for (int i = 0; ; i++) {
            var d = New();
            if (!EnumDisplaySettings(null, i, ref d)) break;
            if (d.dmPelsWidth == cur.dmPelsWidth && d.dmPelsHeight == cur.dmPelsHeight && d.dmBitsPerPel == cur.dmBitsPerPel) set.Add(d.dmDisplayFrequency);
        }
        var a = new int[set.Count]; set.CopyTo(a); return a;
    }

    // Sets the refresh rate for as long as this process runs; 0 = done (DISP_CHANGE_SUCCESSFUL).
    public static int SetRate(int hz) {
        var d = Current(); d.dmDisplayFrequency = hz; d.dmFields = DM_DISPLAYFREQUENCY;
        return ChangeDisplaySettings(ref d, CDS_FULLSCREEN);
    }

    // Back to the mode saved in the registry (the user's own).
    public static int Restore() { return ChangeDisplaySettings(IntPtr.Zero, 0); }
}
