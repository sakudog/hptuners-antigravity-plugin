param(
    [Parameter(Mandatory=$true)]
    [string]$Path,

    [int]$MafStep = 150,
    [double]$MinEct = 75.0,
    [double]$MaxDTps = 3.0,
    [int]$WidebandCh = -1,
    [ValidateSet("auto", "lambda", "eq", "afr1465", "afr1470")]
    [string]$WidebandMode = "auto",
    [int]$CmdEqCh = -1,
    [int]$EthanolCh = -1,
    [double]$PostCatOffset = 0.0,
    [int]$WbLagMs = -1,
    [string]$ComparePrev = "",
    [string]$JsonSummaryOut = "",
    [string]$ExportCsv = ""
)

$ErrorActionPreference = "Stop"
if (-not (Test-Path -LiteralPath $Path)) {
    throw "File not found: $Path"
}

$csCode = @'
using System;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Collections.Generic;
using System.Linq;
using System.Globalization;

public class HplUniversalParser {
    public class Channel {
        public int Order;
        public ushort ChIdx;
        public ushort ParamId;
        public ushort UnitId;
        public double Scale;
        public double Offset;
        public string Name;
        public string Unit;
        public bool IsString { get { return UnitId == 0x0B00; } }
    }

    static byte[] DecompressRawDeflate(byte[] buf, int offset, int len) {
        using (var ms = new MemoryStream(buf, offset, len))
        using (var ds = new DeflateStream(ms, CompressionMode.Decompress))
        using (var outMs = new MemoryStream()) {
            ds.CopyTo(outMs);
            return outMs.ToArray();
        }
    }

    static int FindTag(byte[] buf, string asciiTag, int start) {
        byte[] pat = Encoding.ASCII.GetBytes(asciiTag);
        for (int i = start; i <= buf.Length - pat.Length; i++) {
            bool match = true;
            for (int j = 0; j < pat.Length; j++) {
                if (buf[i + j] != pat[j]) { match = false; break; }
            }
            if (match) return i;
        }
        return -1;
    }

    static string KnownPidName(ushort pid, string unit) {
        switch (pid) {
            case 4: return "Calculated Load";
            case 5: return "ECT";
            case 6: return "STFT Bank 1";
            case 7: return "LTFT Bank 1";
            case 8: return "STFT Bank 2";
            case 9: return "LTFT Bank 2";
            case 10: return "Fuel Rail Pressure (SAE)";
            case 11: return "MAP";
            case 12: return "Engine RPM";
            case 13: return "Vehicle Speed";
            case 14: return "Timing Advance (SAE)";
            case 15: return "IAT";
            case 16: return "MAF Airflow (SAE)";
            case 17: return "Throttle Position (SAE)";
            case 20: return "O2 B1S1";
            case 24: return "O2 B2S1";
            case 36: return "AEM/SAE Wideband Lambda";
            case 52: return "O2S1 Wideband EqRatio (SAE)";
            case 66: return "Control Module Voltage (SAE)";
            case 68: return "Commanded Lambda/EqRatio (SAE)";
            case 73: return "Accel Pedal Pos D";
            case 74: return "Accel Pedal Pos E";
            case 76: return "Commanded Throttle Actuator";
            case 82: return "Ethanol Fuel % (SAE)";
            case 2100: return "Battery/Ignition Voltage";
            case 2111: return "ETC Throttle Position (GM)";
            case 2114: return "Accel Pedal Position (GM)";
            case 2120: return "Engine Oil Pressure";
            case 2124: return "ECT (GM E38)";
            case 2127: return "IAT (GM E38)";
            case 2200: return "IAC Position";
            case 2201: return "IAC Desired";
            case 2220: return "Idle Desired Airflow";
            case 2228: return "Base Running Airflow A";
            case 2229: return "Idle Adaptive / LTIT A";
            case 2230: return "Base Running Airflow B";
            case 2231: return "Idle Adaptive / LTIT B";
            case 2301: return "MAF Frequency";
            case 2320: return "MAF Airflow (GM)";
            case 2321: return "Dynamic Cylinder Airmass";
            case 2510: return "Base Spark Advance";
            case 2513: return "IAT Spark Advance";
            case 2517: return "Torque Mgmt Spark Retard";
            case 2522: return "Flex Fuel Spark Advance";
            case 2610: return "Knock Learn Factor";
            case 2630: return "Knock Retard";
            case 2641: return "Burst Knock Retard";
            case 2701: return "Delivered Engine Torque";
            case 3100: return "Misfire Cyl 1";
            case 3101: return "Misfire Cyl 2";
            case 3102: return "Misfire Cyl 3";
            case 3103: return "Misfire Cyl 4";
            case 3104: return "Misfire Cyl 5";
            case 3105: return "Misfire Cyl 6";
            case 3106: return "Misfire Cyl 7";
            case 3107: return "Misfire Cyl 8";
            case 4100: return "Trans Fluid Temp";
            case 4120: return "Trans Current Gear";
            case 4231: return "Last Shift Time 1-2";
            case 4232: return "Last Shift Time 2-3";
            case 4233: return "Last Shift Time 3-4";
            case 4311: return "TCC Slip Speed";
            case 6001: return "Commanded AFR Hi Res";
            case 6010: return "Commanded EqRatio (GM)";
            case 6020: return "Alcohol / Ethanol % (GM)";
            case 6100: return "O2 B1S1 (GM mV)";
            case 6102: return "O2 B2S1 (GM mV)";
            case 6200: return "Injector Pulse Width B1";
            case 6201: return "Injector Pulse Width B2";
            case 6506: return "Fuel Pump Commanded DC";
            case 6510: return "Desired Fuel Pressure (FSCM)";
            case 6511: return "Fuel Pressure Requested (ECM)";
            default:
                if (unit == "Hz") return "Frequency (" + pid + ")";
                if (unit == "λ") return "Wideband Lambda (" + pid + ")";
                if (unit == "ϕ") return "Eq Ratio (" + pid + ")";
                return "";
        }
    }

    static int FindChByPids(List<Channel> chans, params ushort[] pids) {
        foreach (var p in pids) {
            var c = chans.FirstOrDefault(x => x.ParamId == p);
            if (c != null) return c.ChIdx;
        }
        return -1;
    }

    public class MafBinStat {
        public int Hz;
        public int ClHits;
        public double ClAvgGs;
        public double ClTotPct;
        public double ClB1Pct;
        public double ClB2Pct;
        public int WbHits;
        public int PeHits;
        public double WbErrPct;
        public double PeErrPct;
        public double WbLam;
        public double CmdLam;
    }

    public class LogSummary {
        public string FileName;
        public string ScannerVersion;
        public string Vin;
        public int Snapshots;
        public bool ExactBlocks;
        public double DurationSec;
        public double SampleHz;
        public double EthanolAvg;
        public double ClMeanPct;
        public double BankSplitPct;
        public int ClSamples;
        public double WotWbLamRaw;
        public double WotWbLamAdj;
        public double WotCmdLam;
        public double WotErrPct;
        public int WotSamples;
        public int DetectedWbLagMs;
        public double WotFrpAvg;
        public double WotFrpMin;
        public double WotDesFrpAvg;
        public double WotFpDcMax;
        public double WotKrMax;
        public double AllKrMax;
        public double KlfEnd;
        public double MaxIdcPct;
        public double PeakAirGs;
        public double OilIdlePsi;
        public double OilWotMinPsi;
        public double VoltAvg;
        public double VoltMinWarm;
        public double VoltMinHighRpm;
        public int VoltDipHighRpmFrames;
        public int VoltDipPeOffHighRpmFrames;
        public int VoltDipPeOnFrames;
        public string VoltDiagnosis;
        public double IdleFanTrimShiftPct;
        public double IdleMaxIatC;
        public double C5FprTrimSwingPct;
        public int TransientLeanEvents;
        public int HealthScore;
        public Dictionary<int, MafBinStat> Bins = new Dictionary<int, MafBinStat>();
    }

    public static LogSummary Analyze(string path, int mafStep, double minEct, double maxDTps, int wbOverride, string wbMode, int cmdEqOverride, int ethOverride, double postCatOffset, int wbLagMs, string exportCsv, bool quiet) {
        var summary = new LogSummary { FileName = Path.GetFileName(path) };
        Action<string> log = (s) => { if (!quiet) Console.WriteLine(s); };
        byte[] bytes = File.ReadAllBytes(path);
        string magic = Encoding.ASCII.GetString(bytes, 0, Math.Min(4, bytes.Length));
        bool isAutoSave = (magic == "SS\0\0");
        if (magic != "HPT " && !isAutoSave) throw new Exception("Not a valid HPT .hpl file (magic=" + magic + ")");

        int scPos = FindTag(bytes, "SC\0\0", 0);
        if (scPos < 0) throw new Exception("Could not locate SC channel descriptor block.");

        int count = BitConverter.ToUInt16(bytes, scPos + 19);
        int pos = scPos + 21;
        var channels = new Dictionary<int, Channel>();
        var chanList = new List<Channel>();
        for (int i = 0; i < count; i++) {
            ushort chIdx = BitConverter.ToUInt16(bytes, pos);
            ushort paramId = BitConverter.ToUInt16(bytes, pos + 2);
            ushort unitId = BitConverter.ToUInt16(bytes, pos + 4);
            double scale = BitConverter.ToDouble(bytes, pos + 6);
            double offset = BitConverter.ToDouble(bytes, pos + 14);
            byte nameLen = bytes[pos + 22];
            string chName = nameLen > 0 ? Encoding.UTF8.GetString(bytes, pos + 23, nameLen) : "";
            byte strLen = bytes[pos + 23 + nameLen];
            string unit = Encoding.UTF8.GetString(bytes, pos + 24 + nameLen, strLen);
            var ch = new Channel {
                Order = i, ChIdx = chIdx, ParamId = paramId, UnitId = unitId,
                Scale = scale, Offset = offset, Name = chName, Unit = unit
            };
            channels[chIdx] = ch;
            chanList.Add(ch);
            pos += 24 + nameLen + strLen;
        }

        // Parse MET block (optional on unsaved/truncated SS autosave logs)
        string metText = "";
        int metPos = (pos + 4 <= bytes.Length && Encoding.ASCII.GetString(bytes, pos, 4) == "MET\0")
            ? pos
            : FindTag(bytes, "MET\0", pos);
        if (metPos >= 0 && metPos + 19 <= bytes.Length) {
            int metComp = BitConverter.ToInt32(bytes, metPos + 11);
            if (metComp > 0 && metPos + 19 + metComp <= bytes.Length) {
                byte[] metDec = DecompressRawDeflate(bytes, metPos + 19, metComp);
                metText = Encoding.UTF8.GetString(metDec);
                pos = metPos + 19 + metComp;
            }
        } else if (!isAutoSave) {
            throw new Exception("Could not locate MET block after channel table.");
        }

        log("=== FILE & VEHICLE METADATA ===");
        log("File: " + Path.GetFileName(path) + " (" + bytes.Length + " bytes" + (isAutoSave ? ", VCM Scanner AutoSave SS format" : "") + ")");
        var vcmMatch = Regex.Match(metText, @"VCM Scanner[^\x20-\x7E]*([\d\.]+)");
        if (vcmMatch.Success) { summary.ScannerVersion = vcmMatch.Groups[1].Value; log("Scanner: VCM Scanner " + summary.ScannerVersion); }
        var vinMatch = Regex.Match(metText, @"\b([A-HJ-NPR-Z0-9]{17})\b");
        if (vinMatch.Success) { summary.Vin = vinMatch.Groups[1].Value; log("VIN: " + summary.Vin); }
        var calMatches = Regex.Matches(metText, @"\b(\d{8})\b");
        if (calMatches.Count > 0) {
            var cals = calMatches.Cast<Match>().Select(m => m.Groups[1].Value).Distinct().ToArray();
            log("OS/Calibration IDs: " + string.Join(", ", cals));
        }

        // Decompress & parse all CDG blocks
        var numSamples = new Dictionary<int, List<Tuple<long, double>>>();
        var strSamples = new Dictionary<int, List<Tuple<long, string>>>();
        foreach (var ch in chanList) {
            if (ch.IsString) strSamples[ch.ChIdx] = new List<Tuple<long, string>>();
            else numSamples[ch.ChIdx] = new List<Tuple<long, double>>();
        }
        int maxChIdx = Math.Max(64, chanList.Max(c => (int)c.ChIdx) + 1);
        var lastNum = new double[maxChIdx];
        var hasNum = new bool[maxChIdx];
        var lastStr = new Dictionary<int, string>();

        int rpmCh = FindChByPids(chanList, 12);
        if (rpmCh < 0) rpmCh = chanList[0].ChIdx;

        var rows = new List<Tuple<long, double[]>>();
        int blockNum = 0;
        long totalFrames = 0;
        bool allExact = true;
        long timeBaseMs = 0, lastTs24 = -1;

        while (pos < bytes.Length) {
            if (pos + 4 > bytes.Length) break;
            string tag = Encoding.ASCII.GetString(bytes, pos, 4);
            int cLen, dataStart;
            if (tag == "SS\0\0") {
                if (pos + 26 > bytes.Length) break;
                string subTag = Encoding.ASCII.GetString(bytes, pos + 14, 4);
                if (subTag != "CDG\0") {
                    Console.WriteLine("Skipping non-CDG block subTag=" + subTag + " at 0x" + pos.ToString("X"));
                    break;
                }
                cLen = BitConverter.ToInt32(bytes, pos + 18);
                dataStart = pos + 26;
            } else if (tag == "CDG\0") {
                if (pos + 12 > bytes.Length) break;
                cLen = BitConverter.ToInt32(bytes, pos + 4);
                dataStart = pos + 12;
            } else {
                Console.WriteLine("Stopping at unknown tag at 0x" + pos.ToString("X"));
                break;
            }
            if (cLen <= 0 || dataStart + cLen > bytes.Length) {
                Console.WriteLine("Truncated final block at 0x" + pos.ToString("X") + " (recovered all preceding blocks)");
                break;
            }
            byte[] dec = DecompressRawDeflate(bytes, dataStart, cLen);
            pos = dataStart + cLen;

            int frameCount = BitConverter.ToUInt16(dec, 0);
            int dpos = 2;
            int parsedFrames = 0;
            for (int f = 0; f < frameCount; f++) {
                int ts24 = dec[dpos] | (dec[dpos + 1] << 8) | (dec[dpos + 2] << 16);
                byte nEntries = dec[dpos + 3];
                dpos += 4;
                if (lastTs24 >= 0 && ts24 < lastTs24 - 1000000) timeBaseMs += (1 << 24);
                lastTs24 = ts24;
                long tsMs = timeBaseMs + ts24;
                bool triggerSnap = false;
                for (int e = 0; e < nEntries; e++) {
                    byte cb = dec[dpos++];
                    bool unchanged = (cb & 0x80) != 0;
                    int chIdx = cb & 0x7F;
                    var ch = channels[chIdx];
                    if (ch.IsString) {
                        string sv;
                        if (unchanged) sv = lastStr.ContainsKey(chIdx) ? lastStr[chIdx] : "";
                        else {
                            byte slen = dec[dpos++];
                            sv = Encoding.UTF8.GetString(dec, dpos, slen);
                            dpos += slen;
                            lastStr[chIdx] = sv;
                        }
                        strSamples[chIdx].Add(Tuple.Create(tsMs, sv));
                    } else {
                        double val;
                        if (unchanged) val = hasNum[chIdx] ? lastNum[chIdx] : double.NaN;
                        else {
                            val = BitConverter.ToDouble(dec, dpos);
                            dpos += 8;
                            lastNum[chIdx] = val;
                            hasNum[chIdx] = true;
                        }
                        numSamples[chIdx].Add(Tuple.Create(tsMs, val));
                        if (chIdx == rpmCh) triggerSnap = true;
                    }
                }
                if (triggerSnap) {
                    var snap = new double[maxChIdx];
                    Array.Copy(lastNum, snap, maxChIdx);
                    rows.Add(Tuple.Create(tsMs, snap));
                }
                parsedFrames++;
            }
            if (dpos != dec.Length) allExact = false;
            totalFrames += parsedFrames;
            blockNum++;
        }

        long minTs = rows.Count > 0 ? rows[0].Item1 : 0;
        long maxTs = rows.Count > 0 ? rows[rows.Count - 1].Item1 : 0;
        summary.Snapshots = rows.Count;
        summary.ExactBlocks = allExact;
        summary.DurationSec = (maxTs - minTs) / 1000.0;
        summary.SampleHz = rows.Count / Math.Max(1.0, summary.DurationSec);
        log(string.Format("Decode Check: blocks={0}, frames={1}, snapshots={2}, exactBlocks={3}, finalPos=0x{4:X}/0x{5:X}",
            blockNum, totalFrames, rows.Count, allExact, pos, bytes.Length));
        log(string.Format("Duration: {0:F2} s ({1:F2} min), Sample Rate: ~{2:F1} Hz",
            summary.DurationSec, summary.DurationSec / 60.0, summary.SampleHz));

        // Print Channel Inventory
        log("\n=== CHANNEL INVENTORY (" + chanList.Count + " channels) ===");
        log("ChIdx | ParamId | Hex    | Unit       | Count | Min        | Mean       | Median     | Max        | Known Name");
        log("------+---------+--------+------------+-------+------------+------------+------------+------------+-------------------------");
        foreach (var ch in chanList.OrderBy(c => c.ChIdx)) {
            string kname = !string.IsNullOrEmpty(ch.Name) ? ch.Name : KnownPidName(ch.ParamId, ch.Unit);
            if (ch.IsString) {
                var s = strSamples[ch.ChIdx];
                var dist = string.Join(", ", s.GroupBy(x => x.Item2).Select(g => g.Key + "(" + g.Count() + ")"));
                log(string.Format("{0,5} | {1,7} | 0x{1:X4} | STRING     | {2,5} | {3}", ch.ChIdx, ch.ParamId, s.Count, dist));
                continue;
            }
            var ns = numSamples[ch.ChIdx];
            if (ns.Count == 0) {
                log(string.Format("{0,5} | {1,7} | 0x{1:X4} | {2,-10} |     0 |            |            |            |            | {3}", ch.ChIdx, ch.ParamId, ch.Unit, kname));
                continue;
            }
            var vals = ns.Select(x => x.Item2).Where(v => !double.IsNaN(v)).OrderBy(v => v).ToArray();
            log(string.Format("{0,5} | {1,7} | 0x{1:X4} | {2,-10} | {3,5} | {4,10:F3} | {5,10:F3} | {6,10:F3} | {7,10:F3} | {8}",
                ch.ChIdx, ch.ParamId, ch.Unit, ns.Count, vals[0], vals.Average(), vals[vals.Length/2], vals[vals.Length-1], kname));
        }

        // Export CSV if requested
        if (!string.IsNullOrEmpty(exportCsv)) {
            var numChans = chanList.Where(c => !c.IsString).OrderBy(c => c.ChIdx).ToList();
            using (var sw = new StreamWriter(exportCsv, false, Encoding.UTF8)) {
                var headers = new List<string> { "Time_s" };
                foreach (var c in numChans) {
                    string nm = KnownPidName(c.ParamId, c.Unit);
                    string col = string.IsNullOrEmpty(nm) ? ("PID_" + c.ParamId) : nm.Replace(",", "").Replace(" ", "_");
                    headers.Add(col + "_ch" + c.ChIdx);
                }
                sw.WriteLine(string.Join(",", headers));
                foreach (var r in rows) {
                    var line = new List<string> { (r.Item1 / 1000.0).ToString("F3", CultureInfo.InvariantCulture) };
                    foreach (var c in numChans) {
                        line.Add(r.Item2[c.ChIdx].ToString("G6", CultureInfo.InvariantCulture));
                    }
                    sw.WriteLine(string.Join(",", line));
                }
            }
            log("\nExported CSV to: " + exportCsv);
        }

        // Auto-detect key tuning channels (supports both P01 SAE and E38 GM enhanced PIDs)
        int kmhCh = FindChByPids(chanList, 13);
        int ectCh = FindChByPids(chanList, 5, 2124);
        int iatCh = FindChByPids(chanList, 15, 2127);
        int mapCh = FindChByPids(chanList, 11);
        int tpsCh = FindChByPids(chanList, 17, 2111, 76, 2114);
        int spkCh = FindChByPids(chanList, 14);
        int krCh  = FindChByPids(chanList, 2630);
        int mafHzCh = FindChByPids(chanList, 2301);
        if (mafHzCh < 0) {
            var hzC = chanList.FirstOrDefault(c => c.Unit == "Hz");
            if (hzC != null) mafHzCh = hzC.ChIdx;
        }
        int mafGsCh = FindChByPids(chanList, 2320, 16);
        int stft1Ch = FindChByPids(chanList, 6);
        int ltft1Ch = FindChByPids(chanList, 7);
        int stft2Ch = FindChByPids(chanList, 8);
        int ltft2Ch = FindChByPids(chanList, 9);
        int ipw1Ch = FindChByPids(chanList, 6200);
        int ipw2Ch = FindChByPids(chanList, 6201);
        int cmdAfrCh = FindChByPids(chanList, 6001);
        int cmdEqCh = cmdEqOverride >= 0 ? cmdEqOverride : FindChByPids(chanList, 6010, 68);
        int ethCh = ethOverride >= 0 ? ethOverride : FindChByPids(chanList, 6020, 82);
        int voltCh = FindChByPids(chanList, 2100);

        // Wideband auto-detection (exclude Commanded Lambda/EqRatio channel!)
        int wbCh = wbOverride;
        string detectedWbMode = wbMode;
        if (wbCh < 0) {
            int saeWb = FindChByPids(chanList, 36, 52);
            if (saeWb >= 0 && saeWb != cmdEqCh) {
                wbCh = saeWb;
                if (detectedWbMode == "auto") detectedWbMode = "lambda";
            } else {
                var lamC = chanList.FirstOrDefault(c => c.ChIdx != cmdEqCh && (c.Unit == "λ" || c.Unit.ToLower().Contains("lambda")));
                if (lamC != null) { wbCh = lamC.ChIdx; if (detectedWbMode == "auto") detectedWbMode = "lambda"; }
                else {
                    var afrC = chanList.FirstOrDefault(c => c.Unit.ToUpper() == "AFR" && c.ChIdx != cmdAfrCh);
                    if (afrC != null) { wbCh = afrC.ChIdx; if (detectedWbMode == "auto") detectedWbMode = "afr1465"; }
                }
            }
        } else if (detectedWbMode == "auto") {
            var wc = channels[wbCh];
            var vals = numSamples[wbCh].Select(x => x.Item2).Where(v => v > 0.1).ToArray();
            double med = vals.Length > 0 ? vals.OrderBy(v => v).ElementAt(vals.Length / 2) : 1.0;
            if (wc.Unit == "ϕ") detectedWbMode = "eq";
            else if (med > 5.0) detectedWbMode = "afr1465";
            else detectedWbMode = "lambda";
        }

        int frpCh    = FindChByPids(chanList, 10);
        int desFrpCh = FindChByPids(chanList, 6510, 6511);
        int fpDcCh   = FindChByPids(chanList, 6506);
        int klfCh    = FindChByPids(chanList, 2610);
        int oilCh    = FindChByPids(chanList, 2120);
        if (voltCh < 0) voltCh = FindChByPids(chanList, 66);

        log("\n=== AUTO-DETECTED TUNING CHANNELS ===");
        log(string.Format("RPM=ch{0}, KMH=ch{1}, ECT=ch{2}, IAT=ch{3}, MAP=ch{4}, TPS=ch{5}", rpmCh, kmhCh, ectCh, iatCh, mapCh, tpsCh));
        log(string.Format("MAF_Hz=ch{0}, MAF_g/s=ch{1}, STFT1/2=ch{2}/ch{3}, LTFT1/2=ch{4}/ch{5}", mafHzCh, mafGsCh, stft1Ch, stft2Ch, ltft1Ch, ltft2Ch));
        log(string.Format("CmdEQ=ch{0}, CmdAFR=ch{1}, Wideband=ch{2} (mode={3}), Ethanol=ch{4}, Spark=ch{5}, KR=ch{6}, IPW1/2=ch{7}/ch{8}",
            cmdEqCh, cmdAfrCh, wbCh, detectedWbMode, ethCh, spkCh, krCh, ipw1Ch, ipw2Ch));
        log(string.Format("FRP=ch{0}, DesFRP=ch{1}, PumpDC=ch{2}, KLF=ch{3}, Oil=ch{4}, Volts=ch{5}", frpCh, desFrpCh, fpDcCh, klfCh, oilCh, voltCh));

        // Helper: compute commanded Lambda for a snapshot
        Func<double[], double> getCmdLambda = (d) => {
            if (cmdEqCh >= 0 && d[cmdEqCh] > 0.5 && d[cmdEqCh] < 2.0) {
                if (channels[cmdEqCh].Unit == "λ") return d[cmdEqCh];
                return 1.0 / d[cmdEqCh];
            }
            if (cmdAfrCh >= 0 && d[cmdAfrCh] > 5.0) {
                return d[cmdAfrCh] / 14.68;
            }
            return 1.0;
        };

        // Helper: compute measured Lambda from wideband
        Func<double[], double> getWbLambda = (d) => {
            if (wbCh < 0) return double.NaN;
            double raw = d[wbCh];
            if (raw <= 0.1) return double.NaN;
            if (detectedWbMode == "lambda") return raw;
            if (detectedWbMode == "eq") return 1.0 / raw;
            if (detectedWbMode == "afr1465") return raw / 14.65;
            if (detectedWbMode == "afr1470") return raw / 14.70;
            return raw;
        };

        // Dynamic Wideband Exhaust Transport-Lag Detection (auto when wbLagMs < 0)
        int effWbLagMs = wbLagMs;
        if (wbCh >= 0 && effWbLagMs < 0) {
            var lags = new List<double>();
            for (int i = 1; i < rows.Count - 15; i++) {
                double cPrev = getCmdLambda(rows[i - 1].Item2);
                double cCur  = getCmdLambda(rows[i].Item2);
                if (cPrev > 0.96 && cCur < 0.90 && rows[i].Item2[rpmCh] > 2000) {
                    long t0 = rows[i].Item1;
                    double targetMid = cCur + (cPrev - cCur) * 0.45;
                    for (int j = i + 1; j < rows.Count && (rows[j].Item1 - t0) <= 900; j++) {
                        double wbv = getWbLambda(rows[j].Item2);
                        if (!double.IsNaN(wbv) && wbv <= targetMid) {
                            long dt = rows[j].Item1 - t0;
                            if (dt >= 80 && dt <= 650) lags.Add(dt);
                            break;
                        }
                    }
                    i += 20; // skip ahead past this PE onset
                }
            }
            if (lags.Count > 0) {
                lags.Sort();
                effWbLagMs = (int)Math.Round(lags[lags.Count / 2]);
            } else {
                effWbLagMs = 220; // sensible E38/LS WOT exhaust transport lag default
            }
            effWbLagMs = Math.Max(100, Math.Min(320, effWbLagMs));
        } else if (effWbLagMs < 0) {
            effWbLagMs = 0;
        }
        summary.DetectedWbLagMs = effWbLagMs;

        // Helper: look up wideband Lambda shifted forward by effWbLagMs to align with command/airflow at row index i
        Func<int, double> getAlignedWbLambda = (idx) => {
            if (wbCh < 0) return double.NaN;
            if (effWbLagMs <= 0) return getWbLambda(rows[idx].Item2);
            long targetTs = rows[idx].Item1 + effWbLagMs;
            int k = idx;
            while (k + 1 < rows.Count && rows[k].Item1 < targetTs) k++;
            return getWbLambda(rows[k].Item2);
        };

        // 1. Ethanol / Flex Fuel summary
        if (ethCh >= 0) {
            var ethVals = rows.Where(r => r.Item2[rpmCh] > 400).Select(r => r.Item2[ethCh]).ToArray();
            if (ethVals.Length > 0) {
                summary.EthanolAvg = ethVals.Average();
                log(string.Format("\n=== FLEX FUEL / ETHANOL % (ch{0}) ===", ethCh));
                log(string.Format("Ethanol: min={0:F1}%, avg={1:F1}%, max={2:F1}%", ethVals.Min(), summary.EthanolAvg, ethVals.Max()));
            }
        }

        // 2. Closed-Loop MAF Histogram
        if (mafHzCh >= 0 && stft1Ch >= 0) {
            log(string.Format("\n=== CLOSED-LOOP MAF HISTOGRAM ({0} Hz bins | ECT>={1}C | |dTPS|<{2}% | No DFCO | Stoich CL) ===", mafStep, minEct, maxDTps));
            var clRows = new List<double[]>();
            for (int i = 1; i < rows.Count; i++) {
                var cur = rows[i].Item2;
                var prev = rows[i - 1].Item2;
                if (cur[rpmCh] < 400) continue;
                if (ectCh >= 0 && cur[ectCh] < minEct) continue;
                if (tpsCh >= 0 && Math.Abs(cur[tpsCh] - prev[tpsCh]) > maxDTps) continue;
                if (ipw1Ch >= 0 && cur[ipw1Ch] < 0.8) continue;
                double cmdLam = getCmdLambda(cur);
                if (Math.Abs(cmdLam - 1.0) > 0.025) continue;
                bool hasTrims = Math.Abs(cur[stft1Ch]) > 0.001 || (ltft1Ch >= 0 && Math.Abs(cur[ltft1Ch]) > 0.001) || (stft2Ch >= 0 && Math.Abs(cur[stft2Ch]) > 0.001);
                if (!hasTrims) continue;
                clRows.Add(cur);
            }
            summary.ClSamples = clRows.Count;
            log("Qualifying CL steady samples: " + clRows.Count);
            if (clRows.Count > 0) {
                double allB1 = clRows.Average(r => r[stft1Ch] + (ltft1Ch >= 0 ? r[ltft1Ch] : 0));
                double allB2 = clRows.Average(r => (stft2Ch >= 0 ? r[stft2Ch] : r[stft1Ch]) + (ltft2Ch >= 0 ? r[ltft2Ch] : (ltft1Ch >= 0 ? r[ltft1Ch] : 0)));
                summary.ClMeanPct = (allB1 + allB2) / 2.0;
                summary.BankSplitPct = Math.Abs(allB1 - allB2);

                int minHz = ((int)clRows.Min(r => r[mafHzCh]) / mafStep) * mafStep;
                int maxHz = (((int)clRows.Max(r => r[mafHzCh]) / mafStep) + 1) * mafStep;
                log("Bin Center | Hits | Avg g/s | Avg Tot% | B1 Tot% | B2 Tot% | StdDev% | Mult(75%) | Mult(100%)");
                for (int c = minHz; c <= maxHz; c += mafStep) {
                    double lo = c - mafStep / 2.0, hi = c + mafStep / 2.0;
                    var sub = clRows.Where(r => r[mafHzCh] >= lo && r[mafHzCh] < hi).ToList();
                    if (sub.Count == 0) continue;
                    var tots = sub.Select(r => {
                        double b1 = r[stft1Ch] + (ltft1Ch >= 0 ? r[ltft1Ch] : 0);
                        double b2 = (stft2Ch >= 0 ? r[stft2Ch] : r[stft1Ch]) + (ltft2Ch >= 0 ? r[ltft2Ch] : (ltft1Ch >= 0 ? r[ltft1Ch] : 0));
                        return (b1 + b2) / 2.0;
                    }).ToList();
                    double avgTot = tots.Average();
                    double b1Avg = sub.Average(r => r[stft1Ch] + (ltft1Ch >= 0 ? r[ltft1Ch] : 0));
                    double b2Avg = sub.Average(r => (stft2Ch >= 0 ? r[stft2Ch] : r[stft1Ch]) + (ltft2Ch >= 0 ? r[ltft2Ch] : (ltft1Ch >= 0 ? r[ltft1Ch] : 0)));
                    double std = Math.Sqrt(tots.Average(v => Math.Pow(v - avgTot, 2)));
                    double gs = mafGsCh >= 0 ? sub.Average(r => r[mafGsCh]) : 0;
                    double m75 = 1.0 + (avgTot * 0.75) / 100.0;
                    double m100 = 1.0 + avgTot / 100.0;
                    log(string.Format("{0,6} Hz  | {1,4} | {2,7:F2} | {3,7:F2}% | {4,6:F2}% | {5,6:F2}% | {6,6:F2}% | {7,9:F4} | {8,10:F4}",
                        c, sub.Count, gs, avgTot, b1Avg, b2Avg, std, m75, m100));
                    if (!summary.Bins.ContainsKey(c)) summary.Bins[c] = new MafBinStat { Hz = c };
                    var bs = summary.Bins[c];
                    bs.ClHits = sub.Count; bs.ClAvgGs = gs; bs.ClTotPct = avgTot; bs.ClB1Pct = b1Avg; bs.ClB2Pct = b2Avg;
                }
            }
        }

        // 3. Wideband Lambda % Error Histogram (Lag-Aligned + Optional PostCatOffset)
        if (mafHzCh >= 0 && wbCh >= 0) {
            string offsetNote = postCatOffset > 0.0 ? string.Format(" | PostCat=-{0:F3}L on PE", postCatOffset) : "";
            string lagNote = effWbLagMs > 0 ? string.Format(" | WbLag={0}ms", effWbLagMs) : " | WbLag=0ms";
            log(string.Format("\n=== WIDEBAND LAMBDA ERROR HISTOGRAM ({0} Hz bins | WB ch{1} mode={2}{3}{4}) ===", mafStep, wbCh, detectedWbMode, lagNote, offsetNote));
            var wbAll = new List<Tuple<double[], double, double, double>>();
            var wbPe  = new List<Tuple<double[], double, double, double>>();
            var wbPeRaw = new List<double>();
            for (int i = 1; i < rows.Count; i++) {
                var cur = rows[i].Item2;
                var prev = rows[i - 1].Item2;
                if (cur[rpmCh] < 400) continue;
                if (ectCh >= 0 && cur[ectCh] < minEct) continue;
                if (ipw1Ch >= 0 && cur[ipw1Ch] < 0.8) continue;
                double rawLam = getAlignedWbLambda(i);
                double cLam = getCmdLambda(cur);
                if (double.IsNaN(rawLam) || rawLam < 0.55 || rawLam > 1.35 || cLam < 0.55 || cLam > 1.25) continue;
                bool isPe = cLam < 0.96 || (tpsCh >= 0 && cur[tpsCh] > 70.0);
                double adjLam = (isPe && postCatOffset > 0.0) ? (rawLam - postCatOffset) : rawLam;
                double errPct = ((adjLam / cLam) - 1.0) * 100.0;
                bool steady = (tpsCh < 0) || Math.Abs(cur[tpsCh] - prev[tpsCh]) <= maxDTps;
                if (steady) wbAll.Add(Tuple.Create(cur, errPct, adjLam, cLam));
                if (isPe) {
                    wbPe.Add(Tuple.Create(cur, errPct, adjLam, cLam));
                    // Only include truly settled WOT (skip lift-off puddle spikes <0.72 and shift lean slugs >1.02)
                    int futureIdx = i;
                    long fTs = rows[i].Item1 + effWbLagMs;
                    while (futureIdx + 1 < rows.Count && rows[futureIdx].Item1 < fTs) futureIdx++;
                    bool stillWot = (tpsCh < 0 || rows[futureIdx].Item2[tpsCh] >= 80.0) && getCmdLambda(rows[futureIdx].Item2) < 0.94;
                    if (stillWot && cur[rpmCh] >= 3500 && (tpsCh < 0 || cur[tpsCh] >= 85.0) && rawLam >= 0.72 && rawLam <= 1.02) {
                        wbPeRaw.Add(rawLam);
                    }
                }
            }
            summary.WotSamples = wbPeRaw.Count;
            if (wbPeRaw.Count > 0) {
                summary.WotWbLamRaw = wbPeRaw.Average();
                summary.WotWbLamAdj = summary.WotWbLamRaw - postCatOffset;
                var wotCmds = wbPe.Where(x => x.Item1[rpmCh] >= 3500 && (tpsCh < 0 || x.Item1[tpsCh] >= 85.0) && x.Item4 < 0.94).Select(x => x.Item4).ToList();
                summary.WotCmdLam   = wotCmds.Count > 0 ? wotCmds.Average() : 0.859;
                summary.WotErrPct   = ((summary.WotWbLamAdj / summary.WotCmdLam) - 1.0) * 100.0;
            }
            log("Steady WB samples: " + wbAll.Count + " | PE/WOT WB samples: " + wbPe.Count);
            if (wbAll.Count > 0) {
                int minHz = ((int)wbAll.Min(x => x.Item1[mafHzCh]) / mafStep) * mafStep;
                int maxHz = (((int)wbAll.Max(x => x.Item1[mafHzCh]) / mafStep) + 1) * mafStep;
                log("Bin Center | Hits | Avg g/s | WB Err% | MeasLam | CmdLam | PE Hits | PE Err% | Mult(75%)");
                for (int c = minHz; c <= maxHz; c += mafStep) {
                    double lo = c - mafStep / 2.0, hi = c + mafStep / 2.0;
                    var sub = wbAll.Where(x => x.Item1[mafHzCh] >= lo && x.Item1[mafHzCh] < hi).ToList();
                    var subPe = wbPe.Where(x => x.Item1[mafHzCh] >= lo && x.Item1[mafHzCh] < hi).ToList();
                    if (sub.Count == 0 && subPe.Count == 0) continue;
                    var src = sub.Count > 0 ? sub : subPe;
                    double avgErr = src.Average(x => x.Item2);
                    double peErr = subPe.Count > 0 ? subPe.Average(x => x.Item2) : double.NaN;
                    double gs = mafGsCh >= 0 ? src.Average(x => x.Item1[mafGsCh]) : 0;
                    double m75 = 1.0 + (avgErr * 0.75) / 100.0;
                    double mLamAvg = src.Average(x => x.Item3);
                    double cLamAvg = src.Average(x => x.Item4);
                    string peStr = double.IsNaN(peErr) ? "    -  " : string.Format("{0,6:F2}%", peErr);
                    log(string.Format("{0,6} Hz  | {1,4} | {2,7:F2} | {3,6:F2}% | {4,7:F3} | {5,6:F3} | {6,7} | {7} | {8,9:F4}",
                        c, sub.Count, gs, avgErr, mLamAvg, cLamAvg, subPe.Count, peStr, m75));
                    if (!summary.Bins.ContainsKey(c)) summary.Bins[c] = new MafBinStat { Hz = c };
                    var bs = summary.Bins[c];
                    bs.WbHits = sub.Count; bs.PeHits = subPe.Count; bs.WbErrPct = avgErr;
                    bs.PeErrPct = double.IsNaN(peErr) ? avgErr : peErr;
                    bs.WbLam = mLamAvg; bs.CmdLam = cLamAvg;
                    if (bs.ClAvgGs <= 0) bs.ClAvgGs = gs;
                }
            }
        }

        // 4. Transient / Tip-In Lean-Spike & Knock Audit
        if (tpsCh >= 0 && wbCh >= 0) {
            var tipIns = new List<string>();
            int leanSpikes = 0;
            for (int i = 4; i < rows.Count - 10; i++) {
                var cur = rows[i].Item2;
                if (cur[rpmCh] < 1500) continue;
                if (ectCh >= 0 && cur[ectCh] < minEct) continue;
                // Find ~150ms earlier row
                int pIdx = i - 1;
                while (pIdx > 0 && (rows[i].Item1 - rows[pIdx].Item1) < 120) pIdx--;
                double dTps = cur[tpsCh] - rows[pIdx].Item2[tpsCh];
                if (dTps >= 18.0 && cur[tpsCh] >= 35.0) {
                    long t0 = rows[i].Item1;
                    double worstErr = -999, worstLam = 0, cmdAtWorst = 1.0, maxTipKr = 0;
                    for (int j = i; j < rows.Count && (rows[j].Item1 - t0) <= 600; j++) {
                        double cL = getCmdLambda(rows[j].Item2);
                        double wL = getAlignedWbLambda(j);
                        if (!double.IsNaN(wL) && wL < 1.30 && cL > 0.65) {
                            double adj = (cL < 0.96 && postCatOffset > 0) ? (wL - postCatOffset) : wL;
                            double ep = ((adj / cL) - 1.0) * 100.0;
                            if (ep > worstErr) { worstErr = ep; worstLam = adj; cmdAtWorst = cL; }
                        }
                        if (krCh >= 0 && rows[j].Item2[krCh] > maxTipKr) maxTipKr = rows[j].Item2[krCh];
                    }
                    if (worstErr > 6.5 || maxTipKr > 0.5) {
                        leanSpikes++;
                        tipIns.Add(string.Format("  t={0:F1}s | dTPS=+{1:F0}% (to {2:F0}%) @ {3:F0} RPM | PeakTipInLam={4:F3} vs {5:F3} ({6:+0.0;-0.0}%) | TipKR={7:F2} deg",
                            t0 / 1000.0, dTps, cur[tpsCh], cur[rpmCh], worstLam, cmdAtWorst, worstErr, maxTipKr));
                    }
                    // Cooldown 1.0s
                    while (i + 1 < rows.Count && (rows[i].Item1 - t0) < 1000) i++;
                }
            }
            summary.TransientLeanEvents = leanSpikes;
            log(string.Format("\n=== TRANSIENT / TIP-IN AUDIT (dTPS>=18%/150ms, lag-aligned {0}ms) ===", effWbLagMs));
            log("Flagged tip-in lean/KR events (>6.5% lean or >0.5 deg KR): " + leanSpikes);
            foreach (var s in tipIns.Take(6)) log(s);
        }

        // 5. Knock, High-Load / WOT, FPCM, IDC, & Mechanical Checks
        log("\n=== HEALTH, KNOCK, PE & HIGH-LOAD CHECKS ===");
        if (krCh >= 0) {
            var krEvents = rows.Where(r => r.Item2[krCh] > 0.1).ToList();
            summary.AllKrMax = krEvents.Count > 0 ? krEvents.Max(r => r.Item2[krCh]) : 0.0;
            log(string.Format("Knock Retard (ch{0}): events={1}, max={2:F2} deg", krCh, krEvents.Count, summary.AllKrMax));
            foreach (var r in krEvents.OrderByDescending(x => x.Item2[krCh]).Take(8)) {
                var d = r.Item2;
                log(string.Format("  KR={0:F2} deg @ t={1:F1}s | RPM={2:F0} TPS={3:F1}% MAP={4:F0}kPa Spk={5:F1} IAT={6:F0}C",
                    d[krCh], r.Item1/1000.0, d[rpmCh], tpsCh>=0?d[tpsCh]:0, mapCh>=0?d[mapCh]:0, spkCh>=0?d[spkCh]:0, iatCh>=0?d[iatCh]:0));
            }
        }
        if (ipw1Ch >= 0) {
            summary.MaxIdcPct = rows.Max(r => (r.Item2[ipw1Ch] * r.Item2[rpmCh]) / 1200.0);
            log(string.Format("Max Injector Duty Cycle (B1): {0:F1}% (max IPW={1:F2} ms)", summary.MaxIdcPct, rows.Max(r => r.Item2[ipw1Ch])));
        }
        if (mafGsCh >= 0 && rows.Count > 0) summary.PeakAirGs = rows.Max(r => r.Item2[mafGsCh]);
        if (klfCh >= 0 && rows.Count > 0) summary.KlfEnd = rows[rows.Count - 1].Item2[klfCh];

        var misChans = chanList.Where(c => c.ParamId >= 3100 && c.ParamId <= 3107).ToList();
        if (misChans.Count > 0) {
            double totalMis = misChans.Sum(c => numSamples[c.ChIdx].Where(x => !double.IsNaN(x.Item2)).Select(x => x.Item2).DefaultIfEmpty(0).Max());
            log("Misfire Cylinders 1-8 max count sum: " + totalMis.ToString("F0"));
        }
        if (voltCh >= 0) {
            var runV = rows.Where(r => r.Item2[rpmCh] > 500 && r.Item2[voltCh] > 4.0).Select(r => r.Item2[voltCh]).ToArray();
            if (runV.Length > 0) {
                summary.VoltAvg = runV.Average();
                // Warm running voltage excludes cold crank-to-run transients and uninitialized 0V pre-packet frames
                var warmRun = rows.Where(r => r.Item2[rpmCh] >= 500 && r.Item2[voltCh] > 4.0 && (ectCh < 0 || r.Item2[ectCh] >= 60.0)).ToList();
                var warmV = warmRun.Select(r => r.Item2[voltCh]).ToArray();
                summary.VoltMinWarm = warmV.Length > 0 ? warmV.Min() : runV.Min();
                var hiRpmRows = warmRun.Where(r => r.Item2[rpmCh] >= 4000.0).ToList();
                summary.VoltMinHighRpm = hiRpmRows.Count > 0 ? hiRpmRows.Min(r => r.Item2[voltCh]) : summary.VoltMinWarm;

                var dipRows = warmRun.Where(r => r.Item2[rpmCh] >= 1500.0 && r.Item2[voltCh] < 12.6).ToList();
                var dipHi = dipRows.Where(r => r.Item2[rpmCh] >= 4000.0).ToList();
                var dipPeOffHi = dipHi.Where(r => getCmdLambda(r.Item2) >= 0.96).ToList();
                var dipPeOn = dipRows.Where(r => getCmdLambda(r.Item2) < 0.96).ToList();
                summary.VoltDipHighRpmFrames = dipHi.Count;
                summary.VoltDipPeOffHighRpmFrames = dipPeOffHi.Count;
                summary.VoltDipPeOnFrames = dipPeOn.Count;

                log(string.Format("Battery Voltage (running): min={0:F2}V (warm min={1:F2}V), avg={2:F2}V, max={3:F2}V",
                    runV.Min(), summary.VoltMinWarm, summary.VoltAvg, runV.Max()));

                // Print RPM-band breakdown & isolate mechanical high-RPM vs ECM PE load-shedding when dips exist
                if (summary.VoltMinWarm < 12.6 || dipRows.Count >= 5) {
                    log("  Voltage by RPM band (warm running):");
                    int[][] bands = new int[][] { new int[] { 500, 1000 }, new int[] { 1000, 4000 }, new int[] { 4000, 5000 }, new int[] { 5000, 9000 } };
                    foreach (var b in bands) {
                        var bv = warmRun.Where(r => r.Item2[rpmCh] >= b[0] && r.Item2[rpmCh] < b[1]).Select(r => r.Item2[voltCh]).OrderBy(v => v).ToArray();
                        if (bv.Length > 0) {
                            log(string.Format("    {0,4}-{1,4} RPM (n={2,5}): min={3:F2}V  med={4:F2}V  max={5:F2}V",
                                b[0], b[1], bv.Length, bv[0], bv[bv.Length / 2], bv[bv.Length - 1]));
                        }
                    }
                    log(string.Format("  Dips <12.6V (RPM>=1500): total={0} frames | >=4000 RPM={1} (PE-OFF={2}) | PE-ON={3}",
                        dipRows.Count, dipHi.Count, dipPeOffHi.Count, dipPeOn.Count));
                    if (summary.VoltMinHighRpm < 12.2 && dipPeOffHi.Count >= 5) {
                        summary.VoltDiagnosis = "MECHANICAL_HIGH_RPM";
                        log("  [DIAG] High-RPM voltage dropout (>=4000 RPM even with PE OFF) -> mechanical alternator brush bounce/regulator cutout or belt slip (NOT ECM PE load-shedding).");
                    } else if (dipPeOn.Count >= 5 && dipPeOffHi.Count == 0) {
                        summary.VoltDiagnosis = "PE_CORRELATED";
                        log("  [DIAG] PE-correlated voltage drop -> inspect E38 Alternator Voltage Control (Fitted vs Not Fitted), [ECM] 18102 Fuel System Min Voltage & Fuel System Delay.");
                    } else if (dipRows.Count >= 10 && summary.VoltMinWarm < 12.2) {
                        summary.VoltDiagnosis = "GENERAL_DROPOUT";
                        log("  [DIAG] Running voltage sag <12.2V detected -> inspect alternator output, grounds, and belt tension.");
                    }
                }
            }
        }
        // Idle Fan-On Heat-Soak & MAF Wash Check (ECT 75-88C vs ECT >= 90C stationary idle)
        if (ectCh >= 0 && iatCh >= 0 && kmhCh >= 0 && stft1Ch >= 0) {
            Func<double[], bool> isHotIdle = (d) =>
                d[kmhCh] < 2.0 && d[rpmCh] >= 500.0 && d[rpmCh] <= 1150.0 &&
                (tpsCh < 0 || d[tpsCh] < 22.0) && getCmdLambda(d) >= 0.98;
            var idleLo = rows.Where(r => isHotIdle(r.Item2) && r.Item2[ectCh] >= minEct && r.Item2[ectCh] < 89.0).ToList();
            var idleHi = rows.Where(r => isHotIdle(r.Item2) && r.Item2[ectCh] >= 90.0).ToList();
            var idleAll = idleLo.Concat(idleHi).ToList();
            if (idleAll.Count > 20) {
                summary.IdleMaxIatC = idleAll.Max(r => r.Item2[iatCh]);
            }
            if (idleLo.Count >= 40 && idleHi.Count >= 40) {
                Func<List<Tuple<long, double[]>>, double> avgTrim = (g) => g.Average(r => {
                    double t1 = r.Item2[stft1Ch] + (ltft1Ch >= 0 ? r.Item2[ltft1Ch] : 0.0);
                    double t2 = (stft2Ch >= 0 ? r.Item2[stft2Ch] : r.Item2[stft1Ch]) + (ltft2Ch >= 0 ? r.Item2[ltft2Ch] : (ltft1Ch >= 0 ? r.Item2[ltft1Ch] : 0.0));
                    return 0.5 * (t1 + t2);
                });
                double loTrim = avgTrim(idleLo), hiTrim = avgTrim(idleHi);
                summary.IdleFanTrimShiftPct = hiTrim - loTrim;
                double loIat = idleLo.Average(r => r.Item2[iatCh]);
                double hiIat = idleHi.Average(r => r.Item2[iatCh]);
                double maxIatF = summary.IdleMaxIatC * 9.0 / 5.0 + 32.0;
                if (Math.Abs(summary.IdleFanTrimShiftPct) >= 3.0 || summary.IdleMaxIatC >= 60.0) {
                    log(string.Format("Idle Fan/Heat-Soak Check: ECT 75-88C trim={0:+0.00;-0.00}% (IAT {1:F1}C) vs ECT>=90C trim={2:+0.00;-0.00}% (IAT {3:F1}C, max {4:F0}C/{5:F0}F) | Shift={6:+0.00;-0.00}%",
                        loTrim, loIat, hiTrim, hiIat, summary.IdleMaxIatC, maxIatF, summary.IdleFanTrimShiftPct));
                    log("  [DIAG] Significant fan-on idle trim shift or IAT heat-soak (>=60C/140F) -> shield open cone filter from radiator fan wash & check MAF pipe straightness.");
                }
            }
        }
        // Dead-Headed C5 FPR / Fuel-Pressure Slope Check (idle Hz <= 3300 vs high-load CL Hz >= 7200)
        if (summary.Bins.Count > 0) {
            var lowBins = summary.Bins.Values.Where(b => b.Hz > 0 && b.Hz <= 3300 && b.ClHits >= 20).ToList();
            var hiBins = summary.Bins.Values.Where(b => b.Hz >= 7200 && b.ClHits >= 10).ToList();
            int lowHits = lowBins.Sum(b => b.ClHits);
            int hiHits = hiBins.Sum(b => b.ClHits);
            if (lowHits >= 100 && hiHits >= 40) {
                double lowAvg = lowBins.Sum(b => b.ClTotPct * b.ClHits) / lowHits;
                double hiAvg = hiBins.Sum(b => b.ClTotPct * b.ClHits) / hiHits;
                summary.C5FprTrimSwingPct = hiAvg - lowAvg;
                if (summary.C5FprTrimSwingPct >= 10.0 && lowAvg <= -6.0) {
                    log(string.Format("Fuel-Pressure Slope Check: Idle (<=3300Hz) avg={0:+0.00;-0.00}% vs High-Load CL (>=7200Hz) avg={1:+0.00;-0.00}% (swing {2:+0.00;-0.00}%)",
                        lowAvg, hiAvg, summary.C5FprTrimSwingPct));
                    log("  [DIAG] Strong idle-rich -> high-load-lean trim slope -> classic dead-headed C5 FPR overrun by high-flow pump (verify idle rail PSI; use [ECM] 33392 or convert to return-style FPR).");
                }
            }
        }
        if (oilCh >= 0) {
            var warmIdleOil = rows.Where(r => r.Item2[rpmCh] > 500 && r.Item2[rpmCh] < 1100 && (ectCh < 0 || r.Item2[ectCh] >= minEct) && (kmhCh < 0 || r.Item2[kmhCh] < 3)).Select(r => r.Item2[oilCh] * 0.145038).ToArray();
            var wotOil = rows.Where(r => r.Item2[rpmCh] > 4500 && (tpsCh < 0 || r.Item2[tpsCh] > 80)).Select(r => r.Item2[oilCh] * 0.145038).ToArray();
            if (warmIdleOil.Length > 0) summary.OilIdlePsi = warmIdleOil.Average();
            if (wotOil.Length > 0) summary.OilWotMinPsi = wotOil.Min();
        }

        // High-load & WOT FPCM stats
        var hiLoad = rows.Where(r => r.Item2[rpmCh] > 2500 && ((tpsCh >= 0 && r.Item2[tpsCh] > 50) || (mapCh >= 0 && r.Item2[mapCh] > 85))).ToList();
        var wotStrict = rows.Where(r => r.Item2[rpmCh] > 3500 && (tpsCh >= 0 ? r.Item2[tpsCh] >= 85 : (mapCh >= 0 && r.Item2[mapCh] >= 90))).ToList();
        if (wotStrict.Count > 0) {
            if (frpCh >= 0) { summary.WotFrpAvg = wotStrict.Average(r => r.Item2[frpCh]); summary.WotFrpMin = wotStrict.Min(r => r.Item2[frpCh]); }
            if (desFrpCh >= 0) summary.WotDesFrpAvg = wotStrict.Average(r => r.Item2[desFrpCh]);
            if (fpDcCh >= 0) summary.WotFpDcMax = wotStrict.Max(r => r.Item2[fpDcCh]);
            if (krCh >= 0) summary.WotKrMax = wotStrict.Max(r => r.Item2[krCh]);
        }
        log("High-load frames (RPM>2500 & TPS>50% or MAP>85kPa): " + hiLoad.Count);
        foreach (var r in hiLoad.OrderByDescending(x => mafGsCh >= 0 ? x.Item2[mafGsCh] : x.Item2[rpmCh]).Take(8)) {
            var d = r.Item2;
            double mLam = getWbLambda(d), cLam = getCmdLambda(d);
            double idc = ipw1Ch >= 0 ? (d[ipw1Ch] * d[rpmCh]) / 1200.0 : 0;
            string preCatNote = (postCatOffset > 0.0 && !double.IsNaN(mLam)) ? string.Format(" (EstPreCat={0:F3})", mLam - postCatOffset) : "";
            log(string.Format("  t={0:F1}s | RPM={1:F0} TPS={2:F1}% MAP={3:F0} | MAF={4:F0}Hz/{5:F1}g/s | CmdLam={6:F3} WBLam={7:F3}{8} | Spk={9:F1} KR={10:F1} | IDC={11:F1}%",
                r.Item1/1000.0, d[rpmCh], tpsCh>=0?d[tpsCh]:0, mapCh>=0?d[mapCh]:0,
                mafHzCh>=0?d[mafHzCh]:0, mafGsCh>=0?d[mafGsCh]:0, cLam, double.IsNaN(mLam)?0:mLam, preCatNote,
                spkCh>=0?d[spkCh]:0, krCh>=0?d[krCh]:0, idc));
        }

        // 6. 0-100 Log Health Scorecard
        int score = 100;
        var checks = new List<string>();
        if (summary.ClSamples > 20) {
            double absCl = Math.Abs(summary.ClMeanPct);
            string st = absCl <= 2.0 ? "PASS" : (absCl <= 4.0 ? "WARN" : "ALERT");
            if (st == "WARN") score -= 6; else if (st == "ALERT") score -= 14;
            checks.Add(string.Format("  [{0,-5}] Closed-Loop Convergence:  {1:+0.00;-0.00}% mean trim ({2} steady pts)", st, summary.ClMeanPct, summary.ClSamples));

            string bs = summary.BankSplitPct <= 2.5 ? "PASS" : (summary.BankSplitPct <= 4.5 ? "WARN" : "ALERT");
            if (bs == "WARN") score -= 5; else if (bs == "ALERT") score -= 12;
            checks.Add(string.Format("  [{0,-5}] Bank-to-Bank Balance:     {1:F2}% B1-B2 split", bs, summary.BankSplitPct));
        }
        if (summary.WotSamples > 5) {
            double absW = Math.Abs(summary.WotErrPct);
            string ws = absW <= 2.5 ? "PASS" : (absW <= 5.0 ? "WARN" : "ALERT");
            if (ws == "WARN") score -= 8; else if (ws == "ALERT") score -= 18;
            checks.Add(string.Format("  [{0,-5}] WOT Lambda Accuracy:      {1:F3} vs {2:F3} cmd ({3:+0.00;-0.00}% | lag={4}ms{5})",
                ws, summary.WotWbLamAdj, summary.WotCmdLam, summary.WotErrPct, effWbLagMs, postCatOffset > 0 ? string.Format(", -{0:F3}L post-cat", postCatOffset) : ""));
        }
        if (wotStrict.Count > 0 && frpCh >= 0) {
            double refP = summary.WotDesFrpAvg > 100 ? summary.WotDesFrpAvg : 400.0;
            double droop = refP - summary.WotFrpAvg;
            string fs = (droop <= 12 && summary.WotFpDcMax < 97) ? "PASS" : (droop <= 25 ? "WARN" : "ALERT");
            if (fs == "WARN") score -= 10; else if (fs == "ALERT") score -= 22;
            checks.Add(string.Format("  [{0,-5}] WOT Fuel Rail Pressure:   {1:F1} kPa avg (min {2:F0}, des {3:F0}, max DC {4:F1}%)",
                fs, summary.WotFrpAvg, summary.WotFrpMin, refP, summary.WotFpDcMax));
        }
        if (wotStrict.Count > 0 && krCh >= 0) {
            string ks = (summary.WotKrMax <= 0.5 && summary.KlfEnd <= 0.05) ? "PASS" : (summary.WotKrMax <= 1.5 ? "WARN" : "ALERT");
            if (ks == "WARN") score -= 8; else if (ks == "ALERT") score -= 20;
            checks.Add(string.Format("  [{0,-5}] WOT Knock & KLF:          max WOT KR={1:F2} deg | end KLF={2:F3}", ks, summary.WotKrMax, summary.KlfEnd));
        }
        if (ipw1Ch >= 0 && summary.MaxIdcPct > 0) {
            string is_ = summary.MaxIdcPct <= 80.0 ? "PASS" : (summary.MaxIdcPct <= 90.0 ? "WARN" : "ALERT");
            if (is_ == "WARN") score -= 7; else if (is_ == "ALERT") score -= 15;
            checks.Add(string.Format("  [{0,-5}] Injector Duty Cycle:      {1:F1}% peak IDC", is_, summary.MaxIdcPct));
        }
        if (oilCh >= 0 && (summary.OilIdlePsi > 0 || summary.OilWotMinPsi > 0)) {
            string os = (summary.OilIdlePsi >= 22 && (summary.OilWotMinPsi == 0 || summary.OilWotMinPsi >= 45)) ? "PASS" : "WARN";
            if (os == "WARN") score -= 10;
            checks.Add(string.Format("  [{0,-5}] Oil Pressure:             {1:F1} psi warm idle | {2:F1} psi min WOT", os, summary.OilIdlePsi, summary.OilWotMinPsi));
        }
        if (voltCh >= 0 && summary.VoltAvg > 0) {
            bool severeDropout = (summary.VoltMinHighRpm > 0 && summary.VoltMinHighRpm < 12.2 && (summary.VoltDipHighRpmFrames >= 10 || summary.VoltDipPeOnFrames >= 10));
            string vs = severeDropout ? "ALERT" : ((summary.VoltAvg >= 13.4 && summary.VoltAvg <= 15.2 && summary.VoltMinWarm >= 12.5) ? "PASS" : "WARN");
            if (vs == "WARN") score -= 6; else if (vs == "ALERT") score -= 15;
            string vNote = severeDropout
                ? string.Format("{0:F2} V avg (HIGH-RPM DROP min {1:F2}V | {2})", summary.VoltAvg, summary.VoltMinHighRpm, string.IsNullOrEmpty(summary.VoltDiagnosis) ? "DROPOUT" : summary.VoltDiagnosis)
                : string.Format("{0:F2} V running avg (warm min {1:F2}V)", summary.VoltAvg, summary.VoltMinWarm);
            checks.Add(string.Format("  [{0,-5}] Charging Voltage:         {1}", vs, vNote));
        }
        summary.HealthScore = Math.Max(0, score);
        log(string.Format("\n=== LOG HEALTH SCORECARD: {0}/100 ===", summary.HealthScore));
        foreach (var c in checks) log(c);

        return summary;
    }
}
'@

if (-not ("HplUniversalParser" -as [type])) {
    Add-Type -TypeDefinition $csCode
}
$curSum = [HplUniversalParser]::Analyze($Path, $MafStep, $MinEct, $MaxDTps, $WidebandCh, $WidebandMode, $CmdEqCh, $EthanolCh, $PostCatOffset, $WbLagMs, $ExportCsv, $false)

if (-not [string]::IsNullOrWhiteSpace($ComparePrev)) {
    if (-not (Test-Path -LiteralPath $ComparePrev)) {
        Write-Warning "ComparePrev file not found: $ComparePrev"
    } else {
        $prevSum = [HplUniversalParser]::Analyze($ComparePrev, $MafStep, $MinEct, $MaxDTps, $WidebandCh, $WidebandMode, $CmdEqCh, $EthanolCh, $PostCatOffset, $WbLagMs, "", $true)
        Write-Output ""
        Write-Output ("=== REVISION CONVERGENCE DIFF: {0}  ->  {1} ===" -f $prevSum.FileName, $curSum.FileName)
        Write-Output ("Metric                    | Previous      | Current       | Delta")
        Write-Output ("--------------------------+---------------+---------------+---------------")
        Write-Output ("Health Score (/100)       | {0,13} | {1,13} | {2:+0;-0;0}" -f $prevSum.HealthScore, $curSum.HealthScore, ($curSum.HealthScore - $prevSum.HealthScore))
        Write-Output ("Ethanol Avg (%)           | {0,12:F1}% | {1,12:F1}% | {2:+0.0;-0.0;0.0}%" -f $prevSum.EthanolAvg, $curSum.EthanolAvg, ($curSum.EthanolAvg - $prevSum.EthanolAvg))
        Write-Output ("CL Mean Trim (%)          | {0,12:+0.00;-0.00}% | {1,12:+0.00;-0.00}% | {2:+0.00;-0.00}%" -f $prevSum.ClMeanPct, $curSum.ClMeanPct, ($curSum.ClMeanPct - $prevSum.ClMeanPct))
        Write-Output ("B1-B2 Bank Split (%)      | {0,12:F2}% | {1,12:F2}% | {2:+0.00;-0.00}%" -f $prevSum.BankSplitPct, $curSum.BankSplitPct, ($curSum.BankSplitPct - $prevSum.BankSplitPct))
        Write-Output ("WOT Pre-Cat Est Lambda    | {0,13:F3} | {1,13:F3} | {2:+0.000;-0.000}" -f $prevSum.WotWbLamAdj, $curSum.WotWbLamAdj, ($curSum.WotWbLamAdj - $prevSum.WotWbLamAdj))
        Write-Output ("WOT Fuel Error (%)        | {0,12:+0.00;-0.00}% | {1,12:+0.00;-0.00}% | {2:+0.00;-0.00}%" -f $prevSum.WotErrPct, $curSum.WotErrPct, ($curSum.WotErrPct - $prevSum.WotErrPct))
        Write-Output ("WOT Fuel Pressure (kPa)   | {0,13:F1} | {1,13:F1} | {2:+0.0;-0.0} kPa" -f $prevSum.WotFrpAvg, $curSum.WotFrpAvg, ($curSum.WotFrpAvg - $prevSum.WotFrpAvg))
        Write-Output ("WOT Max Pump DC (%)       | {0,12:F1}% | {1,12:F1}% | {2:+0.0;-0.0}%" -f $prevSum.WotFpDcMax, $curSum.WotFpDcMax, ($curSum.WotFpDcMax - $prevSum.WotFpDcMax))
        Write-Output ("WOT Max KR (deg)          | {0,13:F2} | {1,13:F2} | {2:+0.00;-0.00}" -f $prevSum.WotKrMax, $curSum.WotKrMax, ($curSum.WotKrMax - $prevSum.WotKrMax))
        Write-Output ("Peak Airflow (g/s)        | {0,13:F1} | {1,13:F1} | {2:+0.0;-0.0} g/s" -f $prevSum.PeakAirGs, $curSum.PeakAirGs, ($curSum.PeakAirGs - $prevSum.PeakAirGs))
        Write-Output ("Peak IDC (%)              | {0,12:F1}% | {1,12:F1}% | {2:+0.0;-0.0}%" -f $prevSum.MaxIdcPct, $curSum.MaxIdcPct, ($curSum.MaxIdcPct - $prevSum.MaxIdcPct))
    }
}

if (-not [string]::IsNullOrWhiteSpace($JsonSummaryOut)) {
    $binsOut = @($curSum.Bins.Values | Sort-Object Hz | ForEach-Object {
        [ordered]@{
            hz = $_.Hz; clHits = $_.ClHits; clAvgGs = [Math]::Round($_.ClAvgGs, 3); clTotPct = [Math]::Round($_.ClTotPct, 3)
            clB1Pct = [Math]::Round($_.ClB1Pct, 3); clB2Pct = [Math]::Round($_.ClB2Pct, 3)
            wbHits = $_.WbHits; peHits = $_.PeHits; wbErrPct = [Math]::Round($_.WbErrPct, 3)
            peErrPct = [Math]::Round($_.PeErrPct, 3); wbLam = [Math]::Round($_.WbLam, 4); cmdLam = [Math]::Round($_.CmdLam, 4)
        }
    })
    $obj = [ordered]@{
        fileName = $curSum.FileName; scannerVersion = $curSum.ScannerVersion; vin = $curSum.Vin
        snapshots = $curSum.Snapshots; exactBlocks = $curSum.ExactBlocks
        durationSec = [Math]::Round($curSum.DurationSec, 2); sampleHz = [Math]::Round($curSum.SampleHz, 1)
        ethanolAvg = [Math]::Round($curSum.EthanolAvg, 2); detectedWbLagMs = $curSum.DetectedWbLagMs
        postCatOffset = $PostCatOffset; healthScore = $curSum.HealthScore
        clMeanPct = [Math]::Round($curSum.ClMeanPct, 3); bankSplitPct = [Math]::Round($curSum.BankSplitPct, 3); clSamples = $curSum.ClSamples
        wotWbLamRaw = [Math]::Round($curSum.WotWbLamRaw, 4); wotWbLamAdj = [Math]::Round($curSum.WotWbLamAdj, 4)
        wotCmdLam = [Math]::Round($curSum.WotCmdLam, 4); wotErrPct = [Math]::Round($curSum.WotErrPct, 3); wotSamples = $curSum.WotSamples
        wotFrpAvg = [Math]::Round($curSum.WotFrpAvg, 1); wotFrpMin = [Math]::Round($curSum.WotFrpMin, 1); wotFpDcMax = [Math]::Round($curSum.WotFpDcMax, 1)
        wotKrMax = [Math]::Round($curSum.WotKrMax, 2); allKrMax = [Math]::Round($curSum.AllKrMax, 2); klfEnd = [Math]::Round($curSum.KlfEnd, 3)
        maxIdcPct = [Math]::Round($curSum.MaxIdcPct, 1); peakAirGs = [Math]::Round($curSum.PeakAirGs, 1)
        oilIdlePsi = [Math]::Round($curSum.OilIdlePsi, 1); oilWotMinPsi = [Math]::Round($curSum.OilWotMinPsi, 1)
        voltAvg = [Math]::Round($curSum.VoltAvg, 2); voltMinWarm = [Math]::Round($curSum.VoltMinWarm, 2)
        voltMinHighRpm = [Math]::Round($curSum.VoltMinHighRpm, 2); voltDipHighRpmFrames = $curSum.VoltDipHighRpmFrames
        voltDipPeOffHighRpmFrames = $curSum.VoltDipPeOffHighRpmFrames; voltDipPeOnFrames = $curSum.VoltDipPeOnFrames
        voltDiagnosis = $curSum.VoltDiagnosis; idleFanTrimShiftPct = [Math]::Round($curSum.IdleFanTrimShiftPct, 2)
        idleMaxIatC = [Math]::Round($curSum.IdleMaxIatC, 1); c5FprTrimSwingPct = [Math]::Round($curSum.C5FprTrimSwingPct, 2)
        transientLeanEvents = $curSum.TransientLeanEvents
        bins = $binsOut
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($JsonSummaryOut, ($obj | ConvertTo-Json -Depth 6), $utf8NoBom)
    Write-Output ("Wrote JSON summary: {0}" -f $JsonSummaryOut)
}
