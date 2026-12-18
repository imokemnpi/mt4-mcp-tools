#property strict
#property version "1.306"
#property description "Saves local chart drawings, sends them to the Sub PC and shows Claude's direction panel and the Sub PC's trades."

#include "FxDrawingTypes.mqh"

enum FxForecastTimeframe
{
   ForecastH1 = PERIOD_H1, // H1
   ForecastH4 = PERIOD_H4, // H4
   ForecastD1 = PERIOD_D1, // D1
   ForecastW1 = PERIOD_W1  // W1
};

input string InpChartKey = "main-chart-1";
input int InpBrokerUtcOffsetMinutes = 9999; // Required: server time minus UTC
input string InpOffsetSchedule = ""; // UTC transitions: YYYY.MM.DD HH:MI=minutes;...
input string InpIgnorePrefixes = "OPL_"; // Objects drawn by indicators, not by hand: name prefixes to skip, separated by ;
input int InpDrawingWaitSeconds = 5; // Minimum seconds between saves and after arrow (0 or more)
input string InpSubPcUrl = "https://10.0.0.9"; // Sub PC LAN address, port 443 (empty = no network)
input string InpTokenFile = "FxAnalyzerMain\\lan-token.txt"; // In the MT4 common Files folder
input int InpForecastPollSeconds = 120; // How often to fetch the AI direction (30 or more)
input int InpForecastCellWidth = 28;
input int InpForecastCellHeight = 18;
input string InpForecastHeaderFont = "Segoe UI Semibold";
input int InpForecastHeaderSize = 7;
input string InpForecastArrowFont = "Segoe UI Semibold";
input int InpForecastArrowSize = 8;
input FxForecastTimeframe InpForecastRight = ForecastH4; // Right column, fixed (the left one follows the chart)
input int InpForecastTransparency = 0; // Panel background: 0 = opaque ... 100 = fully see-through (arrows stay solid)
input bool InpShowTrades = true; // Show the Sub PC's trades on this chart (display only)
input bool InpShowClosedTrades = true; // Also the trades closed this week
input int InpTradePollSeconds = 30; // How often to fetch them (15 or more)
input color InpTradeEntryColor = clrGold;
input color InpTradeWinColor = clrLimeGreen; // Target line, and closed with a gain
input color InpTradeLossColor = clrTomato; // Stop line, and closed with a loss

string IgnorePrefixes[];
datetime TransitionUtc[];
int TransitionOffsets[];
string LastObjects = "", SnapshotPath;
const string CandidatePrefix = "__FX_AI_CANDIDATE_";
const string CandidateDescription = "AI entry candidate";
int LockHandle = INVALID_HANDLE;
uint NoticeAt = 0;
bool NoticeOwned = false, FailureLogged = false;
bool SaveAfterCandidate = false;
ulong LastSavedAt = 0, LastCandidateAt = 0;

// Sub PC communication. WebRequest blocks this EA while it waits, so every call is short, runs only
// from OnTimer, at most one per tick, never during or right after (re)initialisation (timeframe
// switches), and backs off when the Sub PC cannot be reached.
const int NetTimeoutMs = 2500;
const uint NetQuietAfterInitMs = 8000;
const ulong NetQuietAfterSaveUs = 4000000; // no call while the saved notice shows or right after a save
string LanToken = "", ForecastPath, TradesPath;
string PendingPush = "";          // newest snapshot saved locally but not yet accepted by the Sub PC
string PendingCapturedAt = "";    // its captured_at, written to <ChartKey>.json.pushed once accepted
bool SlowLogged = false;
uint InitAt = 0, NextNetAt = 0, NextForecastAt = 0, NextTradesAt = 0;
int NetFailures = 0;
bool NetErrorLogged = false;

#include "FxDrawingCommon.mqh"
#include "FxForecastPanel.mqh"
#include "FxTradeLines.mqh"

string Timeframe()
{
   switch(Period())
   {
      case PERIOD_M5: return "M5";
      case PERIOD_M15: return "M15";
      case PERIOD_H1: return "H1";
      case PERIOD_H4: return "H4";
      case PERIOD_D1: return "D1";
      case PERIOD_W1: return "W1";
   }
   return "";
}

// Indicators (e.g. the OPL_ open-price lines) redraw their objects with new names and times on every
// timeframe switch and new bar. They are not hand-drawn lines, so they never count as a change.
void LoadIgnorePrefixes()
{
   string parts[];
   int total = StringSplit(InpIgnorePrefixes, ';', parts), count = 0;
   ArrayResize(IgnorePrefixes, 0);
   for(int i = 0; i < total; i++)
   {
      string prefix = parts[i];
      StringTrimLeft(prefix);
      StringTrimRight(prefix);
      if(prefix == "") continue;
      ArrayResize(IgnorePrefixes, count + 1);
      IgnorePrefixes[count++] = prefix;
   }
}

bool IsIgnored(const string name)
{
   for(int i = 0; i < ArraySize(IgnorePrefixes); i++)
      if(StringFind(name, IgnorePrefixes[i]) == 0) return true;
   return false;
}

bool ReadDrawings(string &out, int &count)
{
   string names[];
   count = 0;
   int total = ObjectsTotal(0, 0, -1);
   for(int i = 0; i < total; i++)
   {
      string name = ObjectName(0, i, 0, -1);
      if(name == "") return false;
      if(StringFind(name, FX_MIRROR_PREFIX) == 0 || StringFind(name, FxTradePrefix) == 0 || IsIgnored(name)) continue;
      int kind = (int)ObjectGetInteger(0, name, OBJPROP_TYPE);
      if(kind != OBJ_HLINE && kind != OBJ_TREND && FxArrowName(kind) == "") continue;
      if(count >= 500) return false;
      ArrayResize(names, count + 1);
      int j = count++;
      while(j > 0 && StringCompare(names[j - 1], name) > 0)
      {
         names[j] = names[j - 1];
         j--;
      }
      names[j] = name;
   }
   out = "[";
   for(int i = 0; i < count; i++)
   {
      string name = names[i], description;
      long kind, shade, width, style;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, kind) ||
         !ObjectGetString(0, name, OBJPROP_TEXT, 0, description) ||
         !ObjectGetInteger(0, name, OBJPROP_COLOR, 0, shade) ||
         !ObjectGetInteger(0, name, OBJPROP_WIDTH, 0, width) ||
         !ObjectGetInteger(0, name, OBJPROP_STYLE, 0, style) ||
         StringLen(description) > 8000) return false;
      string objectKind = kind == OBJ_HLINE ? "horizontal_line" : kind == OBJ_TREND ? "trend_line" : "arrow";
      if(i > 0) out += ",";
      out += "{\"name\":" + JsonString(name) + ",\"kind\":" + JsonString(objectKind);
      out += ",\"description\":" + JsonString(description) + ",\"anchors\":[";
      for(int p = 0; p < (kind == OBJ_TREND ? 2 : 1); p++)
      {
         double price;
         if(!ObjectGetDouble(0, name, OBJPROP_PRICE, p, price) || !MathIsValidNumber(price)) return false;
         if(p > 0) out += ",";
         out += "{\"price\":" + DoubleToString(price, 12);
         if(kind != OBJ_HLINE)
         {
            long time;
            datetime utc;
            if(!ObjectGetInteger(0, name, OBJPROP_TIME, p, time) || !BrokerToUtc((datetime)time, utc)) return false;
            out += ",\"time\":" + JsonString(IsoUtc(utc));
         }
         out += "}";
      }
      out += "],\"color\":" + IntegerToString(shade & 0xFFFFFF) + ",\"width\":" + IntegerToString(width);
      out += ",\"style\":" + IntegerToString(style);
      if(kind == OBJ_TREND)
         out += ",\"ray_right\":" + (ObjectGetInteger(0, name, OBJPROP_RAY_RIGHT) ? "true" : "false");
      if(objectKind == "arrow")
      {
         string direction = "unknown";
         if(kind == OBJ_ARROW_BUY || kind == OBJ_ARROW_UP) direction = "buy";
         if(kind == OBJ_ARROW_SELL || kind == OBJ_ARROW_DOWN) direction = "sell";
         out += ",\"direction\":" + JsonString(direction) + ",\"arrow_type\":" + JsonString(FxArrowName((int)kind));
         long code = kind == OBJ_ARROW ? ObjectGetInteger(0, name, OBJPROP_ARROWCODE) : 0;
         out += ",\"arrow_code\":" + IntegerToString(code);
         if(StringFind(name, CandidatePrefix) == 0)
            out += ",\"record_kind\":\"candidate\"";
      }
      out += "}";
   }
   out += "]";
   return true;
}

void ShowSaved()
{
   if(!NoticeOwned)
   {
      if(ObjectFind(0, FX_SAVED_LABEL) >= 0 || !ObjectCreate(0, FX_SAVED_LABEL, OBJ_LABEL, 0, 0, 0)) return;
      NoticeOwned = true;
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_XDISTANCE, 8);
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_YDISTANCE, 18);
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_COLOR, ChartGetInteger(0, CHART_COLOR_FOREGROUND));
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, FX_SAVED_LABEL, OBJPROP_HIDDEN, true);
      ObjectSetString(0, FX_SAVED_LABEL, OBJPROP_FONT, "Meiryo");
      ObjectSetString(0, FX_SAVED_LABEL, OBJPROP_TEXT, ShortToString(0x4FDD) + ShortToString(0x5B58) + ShortToString(0x6E08) + ShortToString(0x307F));
      ChartRedraw();
   }
   NoticeAt = GetTickCount();
}

bool SaveDrawings()
{
   string objects;
   int objectCount;
   if(!ReadDrawings(objects, objectCount)) return false;
   if(objects == LastObjects) return true;
   string raw = "{\"schema_version\":1,\"chart_id\":" + JsonString(InpChartKey) + ",\"symbol\":" + JsonString(Symbol());
   raw += ",\"chart_timeframe\":" + JsonString(Timeframe()) + ",\"captured_at\":" + JsonString(IsoUtc(TimeGMT()));
   raw += ",\"object_count\":" + IntegerToString(objectCount) + ",\"objects\":" + objects + "}";
   uchar bytes[];
   int count = StringToCharArray(raw, bytes, 0, WHOLE_ARRAY, CP_UTF8) - 1;
   if(count <= 0 || count > 262144) return false;
   string temp = SnapshotPath + ".part";
   int handle = FileOpen(temp, FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(handle == INVALID_HANDLE) return false;
   uint written = FileWriteArray(handle, bytes, 0, count);
   FileFlush(handle);
   FileClose(handle);
   if(written != (uint)count || !FileMove(temp, FILE_COMMON, SnapshotPath, FILE_COMMON | FILE_REWRITE))
   {
      FileDelete(temp, FILE_COMMON);
      return false;
   }
   LastObjects = objects;
   LastSavedAt = GetMicrosecondCount();
   if(LanToken != "") PendingPush = raw; // Only the newest snapshot matters; it replaces an unsent one.
   PendingCapturedAt = JsonField(raw, "captured_at");
   ShowSaved();
   return true;
}

bool DrawCandidate(const string &row[])
{
   if(ArraySize(row) != 8 || row[0] != "1" || StringLen(row[1]) != 32 || !SafeKey(row[1]) ||
      row[2] != Symbol() || (row[3] != "up" && row[3] != "down")) return false;
   long utc = StringToInteger(row[4]), shade = StringToInteger(row[6]), size = StringToInteger(row[7]);
   if(utc < 946684800 || utc > 32503680000 || IntegerToString(utc) != row[4] ||
      shade < 0 || shade > 0xFFFFFF || IntegerToString(shade) != row[6] ||
      size < 1 || size > 5 || IntegerToString(size) != row[7]) return false;
   int dots = 0;
   for(int i = 0; i < StringLen(row[5]); i++)
   {
      ushort ch = StringGetCharacter(row[5], i);
      if(ch == '.' && ++dots == 1) continue;
      if(ch < '0' || ch > '9') return false;
   }
   double price = StringToDouble(row[5]);
   if(price <= 0 || !MathIsValidNumber(price)) return false;
   datetime brokerTime = FxUtcToBroker(utc), checkUtc;
   if(!BrokerToUtc(brokerTime, checkUtc) || (long)checkUtc != utc) return false;
   string name = CandidatePrefix + row[1];
   ENUM_OBJECT kind = row[3] == "up" ? OBJ_ARROW_UP : OBJ_ARROW_DOWN;
   if(ObjectFind(0, name) >= 0)
      return ObjectGetInteger(0, name, OBJPROP_TYPE) == kind &&
             ObjectGetString(0, name, OBJPROP_TEXT) == CandidateDescription;
   if(!ObjectCreate(0, name, kind, 0, brokerTime, price)) return false;
   if(!ObjectSetInteger(0, name, OBJPROP_COLOR, shade) ||
      !ObjectSetInteger(0, name, OBJPROP_WIDTH, size) ||
      !ObjectSetInteger(0, name, OBJPROP_SELECTABLE, true) ||
      !ObjectSetString(0, name, OBJPROP_TEXT, CandidateDescription))
   {
      ObjectDelete(0, name);
      return false;
   }
   return true;
}

bool ApplyCandidateRequest()
{
   string base = "MT4-tmp\\" + InpChartKey;
   string request = base + ".candidate.req";
   int handle = FileOpen(request, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON, 0, CP_UTF8);
   if(handle == INVALID_HANDLE) return false;
   if(FileSize(handle) > 512)
   {
      FileClose(handle);
      FileMove(request, FILE_COMMON, base + ".candidate.invalid", FILE_COMMON | FILE_REWRITE);
      return false;
   }
   string row[];
   int count = StringSplit(FileReadString(handle), '\t', row);
   bool oneLine = FileIsEnding(handle);
   FileClose(handle);
   if(count < 2 || StringLen(row[1]) != 32 || !SafeKey(row[1]))
   {
      FileMove(request, FILE_COMMON, base + ".candidate.invalid", FILE_COMMON | FILE_REWRITE);
      return false;
   }
   bool drawn = oneLine && DrawCandidate(row);
   string receipt = base + "." + row[1] + (drawn ? ".drawn" : ".rejected");
   FileMove(request, FILE_COMMON, receipt, FILE_COMMON | FILE_REWRITE);
   return drawn;
}

// ---------------------------------------------------------------- Sub PC communication

string ReadToken()
{
   int handle = FileOpen(InpTokenFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ, 0, CP_UTF8);
   if(handle == INVALID_HANDLE) return "";
   string token = FileSize(handle) <= 512 ? FileReadString(handle) : "";
   FileClose(handle);
   StringTrimLeft(token);
   StringTrimRight(token);
   if(StringLen(token) < 32 || StringFind(token, " ") >= 0) return "";
   return token;
}

string UrlEncode(const string value)
{
   uchar bytes[];
   int count = StringToCharArray(value, bytes, 0, WHOLE_ARRAY, CP_UTF8) - 1;
   string out = "";
   for(int i = 0; i < count; i++)
   {
      uchar c = bytes[i];
      if((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.')
         out += CharToString(c);
      else
         out += StringFormat("%%%02X", c);
   }
   return out;
}

// One HTTPS call. Returns the HTTP status, or -1 when the request could not be made at all.
int SubPcRequest(const string method, const string path, const string body, string &reply)
{
   char data[], result[];
   string replyHeaders;
   int size = 0;
   if(body != "")
      size = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8) - 1;
   ArrayResize(data, MathMax(size, 0));
   string headers = "Authorization: Bearer " + LanToken + "\r\n";
   if(body != "") headers += "Content-Type: application/json\r\n";
   ResetLastError();
   uint started = GetTickCount();
   int status = WebRequest(method, InpSubPcUrl + path, headers, NetTimeoutMs, data, result, replyHeaders);
   uint took = GetTickCount() - started;
   if(took >= 800 && !SlowLogged)
   {
      Print("FX drawings: a Sub PC request took ", took, " ms (", path, "); the chart waits while it runs.");
      SlowLogged = true;
   }
   reply = ArraySize(result) > 0 ? CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8) : "";
   if(status == -1 && !NetErrorLogged)
   {
      int error = GetLastError();
      if(error == 4060)
         Print("FX drawings: add ", InpSubPcUrl, " to Tools > Options > Expert Advisors > Allow WebRequest for listed URL.");
      else
         Print("FX drawings: Sub PC unreachable (error ", error, "); retrying with backoff. Local saving continues.");
      NetErrorLogged = true;
   }
   return status;
}

void NetResult(const bool ok)
{
   uint now = GetTickCount();
   if(ok)
   {
      if(NetFailures > 0) Print("FX drawings: Sub PC connection restored.");
      NetFailures = 0;
      NetErrorLogged = false;
      NextNetAt = now + 1000;
      return;
   }
   // 15s, 30s, 60s ... up to 10 minutes, so an unreachable Sub PC never stalls the chart every tick.
   NetFailures = MathMin(NetFailures + 1, 6);
   NextNetAt = now + (uint)MathMin(15000 * (1 << (NetFailures - 1)), 600000);
}

// ---------------------------------------------------------------- state kept across timeframe switches
// A timeframe switch reinitialises the EA. Without this it would save the same drawings again (and show
// the notice) on every switch, and could lose a snapshot that was saved but not yet sent.


bool ReadCommonText(const string path, string &text)
{
   int handle = FileOpen(path, FILE_READ | FILE_BIN | FILE_COMMON | FILE_SHARE_READ);
   if(handle == INVALID_HANDLE) return false;
   uchar bytes[];
   int size = (int)FileSize(handle);
   bool ok = size > 0 && size <= 262144 && FileReadArray(handle, bytes, 0, size) == (uint)size;
   FileClose(handle);
   if(ok) text = CharArrayToString(bytes, 0, size, CP_UTF8);
   return ok;
}

void WriteCommonText(const string path, const string text)
{
   int handle = FileOpen(path, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON, 0, CP_UTF8);
   if(handle == INVALID_HANDLE) return;
   FileWriteString(handle, text);
   FileClose(handle);
}

// A string field written by SaveDrawings (values never contain an unescaped quote).
string JsonField(const string raw, const string key)
{
   string marker = "\"" + key + "\":\"";
   int start = StringFind(raw, marker);
   if(start < 0) return "";
   start += StringLen(marker);
   int end = StringFind(raw, "\"", start);
   return end > start ? StringSubstr(raw, start, end - start) : "";
}

void RestoreSavedState()
{
   string raw;
   if(!ReadCommonText(SnapshotPath, raw)) return;
   int start = StringFind(raw, ",\"objects\":");
   if(start < 0 || StringGetCharacter(raw, StringLen(raw) - 1) != '}') return;
   start += 11;
   LastObjects = StringSubstr(raw, start, StringLen(raw) - 1 - start);
   string captured = JsonField(raw, "captured_at"), pushed = "";
   ReadCommonText(SnapshotPath + ".pushed", pushed);
   StringTrimRight(pushed);
   if(LanToken != "" && captured != "" && captured != pushed)
   {
      PendingPush = raw; // saved before the switch but not accepted by the Sub PC yet
      PendingCapturedAt = captured;
   }
}

void MarkPushed()
{
   if(PendingCapturedAt != "") WriteCommonText(SnapshotPath + ".pushed", PendingCapturedAt);
   PendingPush = "";
}

bool PushDrawings()
{
   string reply;
   int status = SubPcRequest("POST", "/ea/drawings", PendingPush, reply);
   if(status == 200)
   {
      MarkPushed();
      return true;
   }
   if(status == 422 || status == 413)
   {
      // The Sub PC refused this snapshot (e.g. symbol not configured there). Resending it will not help.
      Print("FX drawings: Sub PC rejected the drawings: ", StringSubstr(reply, 0, 200));
      MarkPushed();
      return true;
   }
   if(status == 401) Print("FX drawings: Sub PC rejected the token; check common Files\\", InpTokenFile, ".");
   return false;
}

bool WriteRows(const string path, const string row)
{
   string temp = path + ".part";
   int handle = FileOpen(temp, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON, 0, CP_UTF8);
   if(handle == INVALID_HANDLE) return false;
   FileWriteString(handle, row);
   FileClose(handle);
   return FileMove(temp, FILE_COMMON, path, FILE_COMMON | FILE_REWRITE);
}

bool PullForecast()
{
   string reply;
   int status = SubPcRequest("GET", "/ea/forecast?symbol=" + UrlEncode(Symbol()), "", reply);
   NextForecastAt = GetTickCount() + (uint)MathMax(30, InpForecastPollSeconds) * 1000;
   if(status == 204) return true; // No current direction; the panel clears itself when the old one expires.
   if(status != 200) return false;
   StringTrimRight(reply);
   StringReplace(reply, "\r", "");
   StringReplace(reply, "\n", "\r\n");
   if(StringLen(reply) > 0 && StringLen(reply) <= 2048) WriteRows(ForecastPath, reply);
   return true;
}

bool PullTrades()
{
   string reply;
   int status = SubPcRequest("GET", "/ea/trades?symbol=" + UrlEncode(Symbol()), "", reply);
   NextTradesAt = GetTickCount() + (uint)MathMax(15, InpTradePollSeconds) * 1000;
   if(status == 404)
   {
      NextTradesAt = GetTickCount() + 600000; // an older Sub PC without trades; the rest still works
      return true;
   }
   if(status == 204) return true; // No report on the Sub PC now; the last one stays, marked as old.
   if(status != 200) return false;
   if(StringLen(reply) <= 16384 && StringFind(reply, "trades\t1\t") == 0) WriteRows(TradesPath, reply);
   return true;
}

void NetworkTick()
{
   if(LanToken == "" || InpSubPcUrl == "") return;
   uint now = GetTickCount();
   if(now - InitAt < NetQuietAfterInitMs || (int)(now - NextNetAt) < 0) return;
   // WebRequest blocks the EA, and a timeframe switch waits for it. Stay quiet while the saved notice is
   // up, when the user is most likely to switch, and send once the drawing has settled.
   if(NoticeOwned || (LastSavedAt > 0 && GetMicrosecondCount() - LastSavedAt < NetQuietAfterSaveUs)) return;
   if(PendingPush != "") { NetResult(PushDrawings()); return; }
   if((int)(now - NextForecastAt) >= 0) { NetResult(PullForecast()); return; }
   if(InpShowTrades && (int)(now - NextTradesAt) >= 0) NetResult(PullTrades());
}

// ---------------------------------------------------------------- lifecycle

int OnInit()
{
   uint initStarted = GetTickCount();
   if(IsTesting() || !SafeKey(InpChartKey) || Timeframe() == "" ||
      InpDrawingWaitSeconds < 0 || InpForecastPollSeconds < 0 || InpTradePollSeconds < 0 || InpForecastTransparency < 0 || InpForecastTransparency > 100 ||
      InpBrokerUtcOffsetMinutes < -840 || InpBrokerUtcOffsetMinutes > 840 || !LoadOffsetSchedule())
      return INIT_PARAMETERS_INCORRECT;
   LoadIgnorePrefixes();
   SnapshotPath = "MT4-tmp\\" + InpChartKey + ".json";
   ForecastPath = "MT4-tmp\\" + InpChartKey + ".forecast.tsv";
   TradesPath = "MT4-tmp\\" + InpChartKey + ".trades.tsv";
   LockHandle = FileOpen(SnapshotPath + ".lock", FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(LockHandle == INVALID_HANDLE) return INIT_FAILED;
   if(!EventSetTimer(2)) { FileClose(LockHandle); LockHandle = INVALID_HANDLE; return INIT_FAILED; }
   InitAt = GetTickCount();
   NextNetAt = InitAt;
   NextForecastAt = InitAt;
   NextTradesAt = InitAt;
   LanToken = InpSubPcUrl == "" ? "" : ReadToken();
   if(InpSubPcUrl != "" && LanToken == "")
      Print("FX drawings: no LAN token in common Files\\", InpTokenFile, "; Sub PC sync is off, local saving continues.");
   RestoreSavedState();
   // A notice left from before a timeframe switch: take it over and let it expire as usual.
   if(ObjectFind(0, FX_SAVED_LABEL) >= 0)
   {
      NoticeOwned = true;
      NoticeAt = GetTickCount();
   }
   // Show the last known direction at once from the local file; no network call during init.
   FxUpdateForecast(ForecastPath);
   uint took = GetTickCount() - initStarted;
   if(took >= 300) Print("FX drawings: starting took ", took, " ms.");
   return INIT_SUCCEEDED;
}

void OnTimer()
{
   uint now = GetTickCount();
   ulong waitUs = (ulong)InpDrawingWaitSeconds * 1000000;
   bool drawn = !SaveAfterCandidate && ApplyCandidateRequest();
   if(drawn)
   {
      LastCandidateAt = GetMicrosecondCount();
      SaveAfterCandidate = true;
   }
   bool noticeExpired = NoticeOwned && (uint)(now - NoticeAt) >= 2500;
   if(noticeExpired)
   {
      ObjectDelete(0, FX_SAVED_LABEL);
      NoticeOwned = false;
   }
   if(drawn || noticeExpired) ChartRedraw();
   FxUpdateForecast(ForecastPath);
   FxUpdateTrades(TradesPath);
   // Give the chart time to redraw before scanning it, and coalesce successive edits.
   ulong nowUs = GetMicrosecondCount();
   if(drawn || (SaveAfterCandidate && nowUs - LastCandidateAt < waitUs)) return;
   if(LastObjects == "" || nowUs - LastSavedAt >= waitUs)
   {
      SaveAfterCandidate = false;
      if(SaveDrawings()) FailureLogged = false;
      else if(!FailureLogged)
      {
         Print("FX drawing export failed; check chart objects, UTC settings and disk. Previous snapshot retained.");
         FailureLogged = true;
      }
   }
   NetworkTick();
}

void OnDeinit(const int reason)
{
   uint started = GetTickCount();
   EventKillTimer();
   // During a timeframe switch the chart is busy; touching its objects then can stall the terminal.
   // Leave the notice; the next instance takes it over and removes it.
   if(NoticeOwned && reason != REASON_CHARTCHANGE) ObjectDelete(0, FX_SAVED_LABEL);
   NoticeOwned = false;
   if(LockHandle != INVALID_HANDLE) { FileClose(LockHandle); LockHandle = INVALID_HANDLE; }
   // A timeframe switch reinitialises the EA on the same chart: keep the panel so the switch stays
   // light. Remove it only when the EA really leaves the chart.
   if(reason != REASON_CHARTCHANGE)
   {
      FxClearForecast();
      FxClearTrades();
   }
   uint took = GetTickCount() - started;
   if(took >= 300) Print("FX drawings: closing for a ", reason == REASON_CHARTCHANGE ? "timeframe switch" : "reload", " took ", took, " ms.");
}
