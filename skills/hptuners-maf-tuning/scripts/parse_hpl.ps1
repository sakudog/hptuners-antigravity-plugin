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

    public static void Analyze(string path, int mafStep, double minEct, double maxDTps, int wbOverride, string wbMode, int cmdEqOverride, int ethOverride, double postCatOffset, string exportCsv) {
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

        Console.WriteLine("=== FILE & VEHICLE METADATA ===");
        Console.WriteLine("File: " + Path.GetFileName(path) + " (" + bytes.Length + " bytes" + (isAutoSave ? ", VCM Scanner AutoSave SS format" : "") + ")");
        var vcmMatch = Regex.Match(metText, @"VCM Scanner[^\x20-\x7E]*([\d\.]+)");
        if (vcmMatch.Success) Console.WriteLine("Scanner: VCM Scanner " + vcmMatch.Groups[1].Value);
        var vinMatch = Regex.Match(metText, @"\b([A-HJ-NPR-Z0-9]{17})\b");
        if (vinMatch.Success) Console.WriteLine("VIN: " + vinMatch.Groups[1].Value);
        var calMatches = Regex.Matches(metText, @"\b(\d{8})\b");
        if (calMatches.Count > 0) {
            var cals = calMatches.Cast<Match>().Select(m => m.Groups[1].Value).Distinct().ToArray();
            Console.WriteLine("OS/Calibration IDs: " + string.Join(", ", cals));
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
        Console.WriteLine(string.Format("Decode Check: blocks={0}, frames={1}, snapshots={2}, exactBlocks={3}, finalPos=0x{4:X}/0x{5:X}",
            blockNum, totalFrames, rows.Count, allExact, pos, bytes.Length));
        Console.WriteLine(string.Format("Duration: {0:F2} s ({1:F2} min), Sample Rate: ~{2:F1} Hz",
            (maxTs - minTs)/1000.0, (maxTs - minTs)/60000.0, rows.Count / Math.Max(1.0, (maxTs - minTs)/1000.0)));

        // Print Channel Inventory
        Console.WriteLine("\n=== CHANNEL INVENTORY (" + chanList.Count + " channels) ===");
        Console.WriteLine("ChIdx | ParamId | Hex    | Unit       | Count | Min        | Mean       | Median     | Max        | Known Name");
        Console.WriteLine("------+---------+--------+------------+-------+------------+------------+------------+------------+-------------------------");
        foreach (var ch in chanList.OrderBy(c => c.ChIdx)) {
            string kname = !string.IsNullOrEmpty(ch.Name) ? ch.Name : KnownPidName(ch.ParamId, ch.Unit);
            if (ch.IsString) {
                var s = strSamples[ch.ChIdx];
                var dist = string.Join(", ", s.GroupBy(x => x.Item2).Select(g => g.Key + "(" + g.Count() + ")"));
                Console.WriteLine(string.Format("{0,5} | {1,7} | 0x{1:X4} | STRING     | {2,5} | {3}", ch.ChIdx, ch.ParamId, s.Count, dist));
                continue;
            }
            var ns = numSamples[ch.ChIdx];
            if (ns.Count == 0) {
                Console.WriteLine(string.Format("{0,5} | {1,7} | 0x{1:X4} | {2,-10} |     0 |            |            |            |            | {3}", ch.ChIdx, ch.ParamId, ch.Unit, kname));
                continue;
            }
            var vals = ns.Select(x => x.Item2).Where(v => !double.IsNaN(v)).OrderBy(v => v).ToArray();
            Console.WriteLine(string.Format("{0,5} | {1,7} | 0x{1:X4} | {2,-10} | {3,5} | {4,10:F3} | {5,10:F3} | {6,10:F3} | {7,10:F3} | {8}",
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
            Console.WriteLine("\nExported CSV to: " + exportCsv);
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

        Console.WriteLine("\n=== AUTO-DETECTED TUNING CHANNELS ===");
        Console.WriteLine(string.Format("RPM=ch{0}, KMH=ch{1}, ECT=ch{2}, IAT=ch{3}, MAP=ch{4}, TPS=ch{5}", rpmCh, kmhCh, ectCh, iatCh, mapCh, tpsCh));
        Console.WriteLine(string.Format("MAF_Hz=ch{0}, MAF_g/s=ch{1}, STFT1/2=ch{2}/ch{3}, LTFT1/2=ch{4}/ch{5}", mafHzCh, mafGsCh, stft1Ch, stft2Ch, ltft1Ch, ltft2Ch));
        Console.WriteLine(string.Format("CmdEQ=ch{0}, CmdAFR=ch{1}, Wideband=ch{2} (mode={3}), Ethanol=ch{4}, Spark=ch{5}, KR=ch{6}, IPW1/2=ch{7}/ch{8}",
            cmdEqCh, cmdAfrCh, wbCh, detectedWbMode, ethCh, spkCh, krCh, ipw1Ch, ipw2Ch));

        // Helper: compute commanded Lambda for a snapshot
        Func<double[], double> getCmdLambda = (d) => {
            if (cmdEqCh >= 0 && d[cmdEqCh] > 0.5 && d[cmdEqCh] < 2.0) {
                // Note: SAE PID 68 and GM PID 6010 can be EQ (>1 rich) OR Lambda (<1 rich)!
                // Check unit: if unit is ϕ -> EQ ratio (Lambda = 1/EQ); if unit is λ -> Lambda directly
                if (channels[cmdEqCh].Unit == "λ") return d[cmdEqCh];
                return 1.0 / d[cmdEqCh];
            }
            if (cmdAfrCh >= 0 && d[cmdAfrCh] > 5.0) {
                // Estimate stoich from median warm closed-loop CmdAFR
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

        // 1. Ethanol / Flex Fuel summary
        if (ethCh >= 0) {
            var ethVals = rows.Where(r => r.Item2[rpmCh] > 400).Select(r => r.Item2[ethCh]).ToArray();
            if (ethVals.Length > 0) {
                Console.WriteLine(string.Format("\n=== FLEX FUEL / ETHANOL % (ch{0}) ===", ethCh));
                Console.WriteLine(string.Format("Ethanol: min={0:F1}%, avg={1:F1}%, max={2:F1}%", ethVals.Min(), ethVals.Average(), ethVals.Max()));
            }
        }

        // 2. Closed-Loop MAF Histogram
        if (mafHzCh >= 0 && stft1Ch >= 0) {
            Console.WriteLine(string.Format("\n=== CLOSED-LOOP MAF HISTOGRAM ({0} Hz bins | ECT>={1}C | |dTPS|<{2}% | No DFCO | Stoich CL) ===", mafStep, minEct, maxDTps));
            var clRows = new List<double[]>();
            for (int i = 1; i < rows.Count; i++) {
                var cur = rows[i].Item2;
                var prev = rows[i - 1].Item2;
                if (cur[rpmCh] < 400) continue;
                if (ectCh >= 0 && cur[ectCh] < minEct) continue;
                if (tpsCh >= 0 && Math.Abs(cur[tpsCh] - prev[tpsCh]) > maxDTps) continue;
                if (ipw1Ch >= 0 && cur[ipw1Ch] < 0.8) continue; // skip DFCO
                double cmdLam = getCmdLambda(cur);
                if (Math.Abs(cmdLam - 1.0) > 0.025) continue; // skip PE/open-loop enrichment
                bool hasTrims = Math.Abs(cur[stft1Ch]) > 0.001 || (ltft1Ch >= 0 && Math.Abs(cur[ltft1Ch]) > 0.001) || (stft2Ch >= 0 && Math.Abs(cur[stft2Ch]) > 0.001);
                if (!hasTrims) continue;
                clRows.Add(cur);
            }
            Console.WriteLine("Qualifying CL steady samples: " + clRows.Count);
            if (clRows.Count > 0) {
                int minHz = ((int)clRows.Min(r => r[mafHzCh]) / mafStep) * mafStep;
                int maxHz = (((int)clRows.Max(r => r[mafHzCh]) / mafStep) + 1) * mafStep;
                Console.WriteLine("Bin Center | Hits | Avg g/s | Avg Tot% | B1 Tot% | B2 Tot% | StdDev% | Mult(75%) | Mult(100%)");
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
                    Console.WriteLine(string.Format("{0,6} Hz  | {1,4} | {2,7:F2} | {3,7:F2}% | {4,6:F2}% | {5,6:F2}% | {6,6:F2}% | {7,9:F4} | {8,10:F4}",
                        c, sub.Count, gs, avgTot, b1Avg, b2Avg, std, m75, m100));
                }
            }
        }

        // 3. Wideband Lambda % Error Histogram (All Steady + PE/WOT)
        if (mafHzCh >= 0 && wbCh >= 0) {
            string offsetNote = postCatOffset > 0.0 ? string.Format(" | PostCatOffset=-{0:F3}L on PE/WOT", postCatOffset) : "";
            Console.WriteLine(string.Format("\n=== WIDEBAND LAMBDA ERROR HISTOGRAM ({0} Hz bins | WB ch{1} mode={2}{3}) ===", mafStep, wbCh, detectedWbMode, offsetNote));
            var wbAll = new List<Tuple<double[], double, double, double>>(); // row, errPct, measLam, cmdLam
            var wbPe  = new List<Tuple<double[], double, double, double>>();
            for (int i = 1; i < rows.Count; i++) {
                var cur = rows[i].Item2;
                var prev = rows[i - 1].Item2;
                if (cur[rpmCh] < 400) continue;
                if (ectCh >= 0 && cur[ectCh] < minEct) continue;
                if (ipw1Ch >= 0 && cur[ipw1Ch] < 0.8) continue;
                double rawLam = getWbLambda(cur);
                double cLam = getCmdLambda(cur);
                if (double.IsNaN(rawLam) || rawLam < 0.55 || rawLam > 1.35 || cLam < 0.55 || cLam > 1.25) continue;
                bool isPe = cLam < 0.96 || (tpsCh >= 0 && cur[tpsCh] > 70.0);
                double adjLam = (isPe && postCatOffset > 0.0) ? (rawLam - postCatOffset) : rawLam;
                double errPct = ((adjLam / cLam) - 1.0) * 100.0;
                bool steady = (tpsCh < 0) || Math.Abs(cur[tpsCh] - prev[tpsCh]) <= maxDTps;
                if (steady) wbAll.Add(Tuple.Create(cur, errPct, adjLam, cLam));
                if (isPe) wbPe.Add(Tuple.Create(cur, errPct, adjLam, cLam));
            }
            Console.WriteLine("Steady WB samples: " + wbAll.Count + " | PE/WOT WB samples: " + wbPe.Count);
            if (wbAll.Count > 0) {
                int minHz = ((int)wbAll.Min(x => x.Item1[mafHzCh]) / mafStep) * mafStep;
                int maxHz = (((int)wbAll.Max(x => x.Item1[mafHzCh]) / mafStep) + 1) * mafStep;
                Console.WriteLine("Bin Center | Hits | Avg g/s | WB Err% | MeasLam | CmdLam | PE Hits | PE Err% | Mult(75%)");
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
                    string peStr = double.IsNaN(peErr) ? "    -  " : string.Format("{0,6:F2}%", peErr);
                    Console.WriteLine(string.Format("{0,6} Hz  | {1,4} | {2,7:F2} | {3,6:F2}% | {4,7:F3} | {5,6:F3} | {6,7} | {7} | {8,9:F4}",
                        c, sub.Count, gs, avgErr, src.Average(x => x.Item3), src.Average(x => x.Item4), subPe.Count, peStr, m75));
                }
            }
        }

        // 4. Knock, High-Load / WOT, IDC, & Health Checks
        Console.WriteLine("\n=== HEALTH, KNOCK, PE & HIGH-LOAD CHECKS ===");
        if (krCh >= 0) {
            var krEvents = rows.Where(r => r.Item2[krCh] > 0.1).ToList();
            Console.WriteLine(string.Format("Knock Retard (ch{0}): events={1}, max={2:F2} deg", krCh, krEvents.Count, krEvents.Count > 0 ? krEvents.Max(r => r.Item2[krCh]) : 0.0));
            foreach (var r in krEvents.OrderByDescending(x => x.Item2[krCh]).Take(8)) {
                var d = r.Item2;
                Console.WriteLine(string.Format("  KR={0:F2} deg @ t={1:F1}s | RPM={2:F0} TPS={3:F1}% MAP={4:F0}kPa Spk={5:F1} IAT={6:F0}C",
                    d[krCh], r.Item1/1000.0, d[rpmCh], tpsCh>=0?d[tpsCh]:0, mapCh>=0?d[mapCh]:0, spkCh>=0?d[spkCh]:0, iatCh>=0?d[iatCh]:0));
            }
        }
        if (ipw1Ch >= 0) {
            double maxIdc = rows.Max(r => (r.Item2[ipw1Ch] * r.Item2[rpmCh]) / 1200.0);
            Console.WriteLine(string.Format("Max Injector Duty Cycle (B1): {0:F1}% (max IPW={1:F2} ms)", maxIdc, rows.Max(r => r.Item2[ipw1Ch])));
        }
        var misChans = chanList.Where(c => c.ParamId >= 3100 && c.ParamId <= 3107).ToList();
        if (misChans.Count > 0) {
            double totalMis = misChans.Sum(c => numSamples[c.ChIdx].Where(x => !double.IsNaN(x.Item2)).Select(x => x.Item2).DefaultIfEmpty(0).Max());
            Console.WriteLine("Misfire Cylinders 1-8 max count sum: " + totalMis.ToString("F0"));
        }
        if (voltCh >= 0) {
            var runV = rows.Where(r => r.Item2[rpmCh] > 500).Select(r => r.Item2[voltCh]).ToArray();
            if (runV.Length > 0) Console.WriteLine(string.Format("Battery Voltage (running): min={0:F2}V, avg={1:F2}V, max={2:F2}V", runV.Min(), runV.Average(), runV.Max()));
        }
        // High-load summary
        var hiLoad = rows.Where(r => r.Item2[rpmCh] > 2500 && ((tpsCh >= 0 && r.Item2[tpsCh] > 50) || (mapCh >= 0 && r.Item2[mapCh] > 85))).ToList();
        Console.WriteLine("High-load frames (RPM>2500 & TPS>50% or MAP>85kPa): " + hiLoad.Count);
        foreach (var r in hiLoad.OrderByDescending(x => mafGsCh >= 0 ? x.Item2[mafGsCh] : x.Item2[rpmCh]).Take(8)) {
            var d = r.Item2;
            double mLam = getWbLambda(d), cLam = getCmdLambda(d);
            double idc = ipw1Ch >= 0 ? (d[ipw1Ch] * d[rpmCh]) / 1200.0 : 0;
            string preCatNote = (postCatOffset > 0.0 && !double.IsNaN(mLam)) ? string.Format(" (EstPreCat={0:F3})", mLam - postCatOffset) : "";
            Console.WriteLine(string.Format("  t={0:F1}s | RPM={1:F0} TPS={2:F1}% MAP={3:F0} | MAF={4:F0}Hz/{5:F1}g/s | CmdLam={6:F3} WBLam={7:F3}{8} | Spk={9:F1} KR={10:F1} | IDC={11:F1}%",
                r.Item1/1000.0, d[rpmCh], tpsCh>=0?d[tpsCh]:0, mapCh>=0?d[mapCh]:0,
                mafHzCh>=0?d[mafHzCh]:0, mafGsCh>=0?d[mafGsCh]:0, cLam, double.IsNaN(mLam)?0:mLam, preCatNote,
                spkCh>=0?d[spkCh]:0, krCh>=0?d[krCh]:0, idc));
        }
    }
}
'@

if (-not ("HplUniversalParser" -as [type])) {
    Add-Type -TypeDefinition $csCode
}
[HplUniversalParser]::Analyze($Path, $MafStep, $MinEct, $MaxDTps, $WidebandCh, $WidebandMode, $CmdEqCh, $EthanolCh, $PostCatOffset, $ExportCsv)
