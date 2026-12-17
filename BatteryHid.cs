using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

// Windows'un kendisinin göstermediği cihazlar için doğrudan HID üzerinden pil okuma.
public class HidBattery {
    public string Name;
    public int Percent;          // 0-100, bilinmiyorsa -1
    public bool Charging;
    public string Note;          // ek bilgi (ör. neden okunamadığı)
}

public static class BatteryHid {
    [StructLayout(LayoutKind.Sequential)] struct SP_DEVICE_INTERFACE_DATA { public int cbSize; public Guid g; public int Flags; public IntPtr Reserved; }
    [StructLayout(LayoutKind.Sequential)] struct HIDP_CAPS {
        public ushort Usage, UsagePage, InputReportByteLength, OutputReportByteLength, FeatureReportByteLength;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)] public ushort[] Reserved;
        public ushort NumberLinkCollectionNodes, NumberInputButtonCaps, NumberInputValueCaps, NumberInputDataIndices,
                      NumberOutputButtonCaps, NumberOutputValueCaps, NumberOutputDataIndices,
                      NumberFeatureButtonCaps, NumberFeatureValueCaps, NumberFeatureDataIndices;
    }
    [StructLayout(LayoutKind.Sequential)] struct XINPUT_BATTERY_INFORMATION { public byte BatteryType; public byte BatteryLevel; }

    [DllImport("hid.dll")] static extern void HidD_GetHidGuid(out Guid g);
    [DllImport("hid.dll")] static extern bool HidD_GetPreparsedData(SafeFileHandle h, out IntPtr p);
    [DllImport("hid.dll")] static extern bool HidD_FreePreparsedData(IntPtr p);
    [DllImport("hid.dll")] static extern int  HidP_GetCaps(IntPtr p, out HIDP_CAPS c);
    [DllImport("hid.dll")] static extern bool HidD_GetFeature(SafeFileHandle h, byte[] b, int len);
    [DllImport("hid.dll", CharSet = CharSet.Unicode)] static extern bool HidD_GetProductString(SafeFileHandle h, StringBuilder b, int len);
    [DllImport("setupapi.dll", SetLastError = true)] static extern IntPtr SetupDiGetClassDevs(ref Guid g, IntPtr e, IntPtr w, int f);
    [DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiEnumDeviceInterfaces(IntPtr s, IntPtr d, ref Guid g, int i, ref SP_DEVICE_INTERFACE_DATA di);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr s, ref SP_DEVICE_INTERFACE_DATA di, IntPtr detail, int size, out int req, IntPtr dev);
    [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(IntPtr s);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
    [DllImport("xinput1_4.dll")] static extern int XInputGetBatteryInformation(int user, byte devType, out XINPUT_BATTERY_INFORMATION info);

    const uint GENERIC_RW = 0xC0000000, SHARE_RW = 3, OPEN_EXISTING = 3, FILE_FLAG_OVERLAPPED = 0x40000000;

    static List<string> HidPaths() {
        var list = new List<string>(); Guid g; HidD_GetHidGuid(out g);
        IntPtr set = SetupDiGetClassDevs(ref g, IntPtr.Zero, IntPtr.Zero, 0x12); // PRESENT | DEVICEINTERFACE
        if (set == IntPtr.Zero || set == new IntPtr(-1)) return list;
        var di = new SP_DEVICE_INTERFACE_DATA(); di.cbSize = Marshal.SizeOf(di);
        for (int i = 0; SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref g, i, ref di); i++) {
            int req; SetupDiGetDeviceInterfaceDetail(set, ref di, IntPtr.Zero, 0, out req, IntPtr.Zero);
            IntPtr buf = Marshal.AllocHGlobal(req);
            Marshal.WriteInt32(buf, IntPtr.Size == 8 ? 8 : 6);
            if (SetupDiGetDeviceInterfaceDetail(set, ref di, buf, req, out req, IntPtr.Zero))
                list.Add(Marshal.PtrToStringUni(new IntPtr(buf.ToInt64() + 4)));
            Marshal.FreeHGlobal(buf);
        }
        SetupDiDestroyDeviceInfoList(set);
        return list;
    }

    static SafeFileHandle Open(string path) {
        return CreateFile(path, GENERIC_RW, SHARE_RW, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, IntPtr.Zero);
    }

    static HIDP_CAPS Caps(SafeFileHandle h) {
        IntPtr pp; HIDP_CAPS c = new HIDP_CAPS();
        if (HidD_GetPreparsedData(h, out pp)) { HidP_GetCaps(pp, out c); HidD_FreePreparsedData(pp); }
        return c;
    }

    static string Product(SafeFileHandle h) {
        var sb = new StringBuilder(128);
        return HidD_GetProductString(h, sb, 256) ? sb.ToString().Trim() : "";
    }

    static byte[] ReadReport(FileStream fs, int len, int timeoutMs) {
        var b = new byte[len];
        try {
            var t = fs.ReadAsync(b, 0, len);
            if (!t.Wait(timeoutMs)) return null;
            return t.Result > 0 ? b : null;
        } catch { return null; }
    }

    // ---------------------------------------------------------------------
    // ATK / VXE / VGN (VID 0x373B) 2.4 GHz alıcılar
    // Kanal: Usage Page 0xFF02, 17 baytlık rapor, Report ID 0x08
    // İstek : 08 04 00 .. 00 49   (son bayt = 0x55 - 0x08 - komut)
    // Cevap : 08 04 .. .. .. .. [6]=yüzde [7]=şarj [8..9]=mV
    // ---------------------------------------------------------------------
    public static List<HidBattery> ReadAtk() {
        var result = new List<HidBattery>();
        var seen = new HashSet<string>();
        foreach (var p in HidPaths()) {
            string lp = p.ToLowerInvariant();
            if (lp.IndexOf("vid_373b") < 0) continue;
            int pidAt = lp.IndexOf("pid_");
            string pid = pidAt >= 0 ? lp.Substring(pidAt + 4, 4) : lp;
            if (seen.Contains(pid)) continue;
            using (var h = Open(p)) {
                if (h.IsInvalid) continue;
                var c = Caps(h);
                if (c.UsagePage != 0xFF02 || c.OutputReportByteLength != 17 || c.InputReportByteLength != 17) continue;
                string prod = Product(h);
                try {
                    using (var fs = new FileStream(h, FileAccess.ReadWrite, 17, true)) {
                        var pkt = new byte[17]; pkt[0] = 0x08; pkt[1] = 0x04; pkt[16] = 0x49;
                        var w = fs.WriteAsync(pkt, 0, 17); if (!w.Wait(1000)) continue;
                        for (int i = 0; i < 5; i++) {
                            var r = ReadReport(fs, 17, 800);
                            if (r == null) break;
                            if (r[0] != 0x08 || r[1] != 0x04) continue;
                            int pct = r[6]; int mv = (r[8] << 8) | r[9];
                            if (pct > 100 || (pct == 0 && mv == 0)) break;   // fare kapalı / uykuda
                            seen.Add(pid);
                            string name = "ATK " + (prod.Length > 0 ? prod : "Mouse");
                            name = name.Replace("dongle-L", "").Replace("dongle", "").Trim();
                            result.Add(new HidBattery { Name = name, Percent = pct, Charging = r[7] != 0,
                                                        Note = mv > 0 ? (mv / 1000.0).ToString("0.00") + " V" : null });
                            break;
                        }
                    }
                } catch { }
            }
        }
        return result;
    }

    // ---------------------------------------------------------------------
    // Sony DualShock 4 (Wireless Controller)
    // USB rapor 0x01 -> bayt 30 ; Bluetooth rapor 0x11 -> bayt 32
    // alt 4 bit = seviye (0-10, şarjda 0-11), bit 4 = kablo takılı
    // Bluetooth'ta kol varsayılan olarak pil içermeyen kısa rapor (0x01) yollar;
    // allowExtended=true ise özellik raporu 0x05 okunarak tam rapora (0x11) geçirilir.
    // ---------------------------------------------------------------------
    public static List<HidBattery> ReadDualShock4(bool allowExtended) {
        var result = new List<HidBattery>();
        string[] pids = { "05c4", "09cc", "0ba0" };
        foreach (var p in HidPaths()) {
            string lp = p.ToLowerInvariant();
            if (lp.IndexOf("054c") < 0) continue;
            bool match = false; foreach (var id in pids) if (lp.IndexOf("pid_" + id) >= 0 || lp.IndexOf("pid&" + id) >= 0) match = true;
            if (!match) continue;
            bool bt = lp.IndexOf("00001124-0000-1000-8000-00805f9b34fb") >= 0;
            using (var h = Open(p)) {
                if (h.IsInvalid) continue;
                var c = Caps(h);
                if (c.UsagePage != 0x01 || c.Usage != 0x05 || c.InputReportByteLength == 0) continue;
                string name = "PS4 Kolu (" + (Product(h).Length > 0 ? Product(h) : "DualShock 4") + ")";
                try {
                    using (var fs = new FileStream(h, FileAccess.Read, c.InputReportByteLength, true)) {
                        var r = ReadReport(fs, c.InputReportByteLength, 1000);
                        if (r != null && bt && r[0] == 0x01 && allowExtended) {
                            var f = new byte[Math.Max((int)c.FeatureReportByteLength, 64)]; f[0] = 0x05;
                            HidD_GetFeature(h, f, f.Length);
                            for (int i = 0; i < 10 && r != null && r[0] != 0x11; i++) r = ReadReport(fs, c.InputReportByteLength, 500);
                        }
                        int idx = -1;
                        if (r != null && r[0] == 0x11) idx = 32;
                        else if (r != null && r[0] == 0x01 && !bt) idx = 30;

                        if (idx > 0 && r.Length > idx) {
                            int lvl = r[idx] & 0x0F; bool cable = (r[idx] & 0x10) != 0;
                            int pct = Math.Min(lvl * 10, 100);
                            result.Add(new HidBattery { Name = name, Percent = pct, Charging = cable && lvl < 11 });
                        } else if (r != null) {
                            result.Add(new HidBattery { Name = name, Percent = -1, Note = "ds4-basic" });
                        }
                    }
                } catch { }
            }
        }
        return result;
    }

    // ---------------------------------------------------------------------
    // Xbox kolları (XInput) - Windows sadece 4 kademe verir
    // ---------------------------------------------------------------------
    public static List<HidBattery> ReadXInput() {
        var result = new List<HidBattery>();
        for (int i = 0; i < 4; i++) {
            XINPUT_BATTERY_INFORMATION bi;
            try { if (XInputGetBatteryInformation(i, 0, out bi) != 0) continue; } catch { break; }
            if (bi.BatteryType == 0) continue;                 // bağlı değil
            if (bi.BatteryType == 1) continue;                 // kablolu, pil yok
            int[] map = { 5, 30, 65, 100 };
            result.Add(new HidBattery { Name = "Xbox Kolu " + (i + 1), Percent = map[Math.Min((int)bi.BatteryLevel, 3)], Note = "yaklaşık" });
        }
        return result;
    }
}
