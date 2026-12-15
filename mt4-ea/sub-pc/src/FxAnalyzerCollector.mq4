#property strict
#property version "2.200"
#property description "Collects chart observations for the local FX Analyzer file service."

input string InpSourceId = "mt4-local";
input string InpChartKey = "chart-1";
input int InpBrokerUtcOffsetMinutes = 9999; // Required: server time minus UTC
input string InpOffsetSchedule = ""; // UTC transitions: YYYY.MM.DD HH:MI=minutes;...
input ENUM_APPLIED_PRICE InpSmaAppliedPrice = PRICE_CLOSE;
input int InpClosedBarsPerTimeframe = 100;
input int InpCaptureIntervalMinutes = 5; // Regular market capture interval in minutes
input int InpPollSeconds = 2;
input int InpMaxQueuedSnapshots = 1000;
input bool InpUpDownArrowsAsTradeDirections = true;
input bool InpSyncedLinesInBackground = false;

enum FxForecastTimeframe
{
   ForecastH1 = PERIOD_H1, // H1
   ForecastH4 = PERIOD_H4, // H4
   ForecastD1 = PERIOD_D1, // D1
   ForecastW1 = PERIOD_W1  // W1
};

input int InpForecastCellWidth = 28;
input int InpForecastCellHeight = 18;
input string InpForecastHeaderFont = "Segoe UI Semibold";
input int InpForecastHeaderSize = 7;
input string InpForecastArrowFont = "Segoe UI Semibold";
input int InpForecastArrowSize = 8;
input FxForecastTimeframe InpForecastRight = ForecastH4; // Right column, fixed (the left one follows the chart)
input int InpForecastTransparency = 0; // Panel background: 0 = opaque ... 100 = fully see-through (arrows stay solid)

const int MAX_PAYLOAD = 2097152;
ENUM_TIMEFRAMES Frames[] = {PERIOD_M1, PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4, PERIOD_D1, PERIOD_W1};
string FrameNames[] = {"M1", "M5", "M15", "H1", "H4", "D1", "W1"};
datetime TransitionUtc[];
int TransitionOffsets[];
string BaseFolder, OutboxFolder, RejectedFolder;
int LockHandle = INVALID_HANDLE;
long Sequence = 0;
long LastCaptureSlot = -1;
uint LagSince = 0;
uint LastWarningAt = 0;
bool ForceCapture = true, NeedBaseline = true;
bool HistoryComplete = true;
string StreamId = "", PreviousEventId = "", SettingsVersion = "";
string PreviousBarKeys[], PreviousBarItems[], CurrentBarKeys[], CurrentBarItems[];
string PreviousObjectNames[], PreviousObjectItems[], CurrentObjectNames[], CurrentObjectItems[];
datetime PreviousOpen[], CandidateOpen[];
string HandledRequests[];
string RequestFolder, ReceiptFolder;
bool CaptureErrorSeen = false;
bool DrawingErrorSeen = false;

#include "FxDrawingTypes.mqh"
#include "FxDrawingCommon.mqh"
#include "FxDrawingProjection.mqh"
const string CandidatePrefix = "__FX_AI_CANDIDATE_";
const string CandidateDescription = "AI entry candidate";
#include "FxDrawingCandidate.mqh"
#include "FxForecastPanel.mqh"

void ApplySubPcCandidate()
{
   string folder = BaseFolder + "\\ai-arrows\\";
   string file;
   long search = FileFindFirst(folder + "*.req", file, FILE_COMMON);
   if(search == INVALID_HANDLE) return;
   FileFindClose(search);
   string id = StringSubstr(file, 0, StringLen(file) - 4);
   if(!FxHexId(id, 32)) return;
   string request = folder + file;
   int handle = FileOpen(request, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON, 0, CP_UTF8);
   if(handle == INVALID_HANDLE) return;
   string row[];
   bool valid = false;
   if(FileSize(handle) <= 512)
   {
      int count = StringSplit(FileReadString(handle), '\t', row);
      valid = count == 8 && FileIsEnding(handle) && row[1] == id;
   }
   FileClose(handle);
   bool drawn = valid && DrawCandidate(row);
   string receipt = folder + id + (drawn ? ".drawn" : ".rejected");
   if(drawn) ChartRedraw();
   FileMove(request, FILE_COMMON, receipt, FILE_COMMON | FILE_REWRITE);
}


string AppliedPriceName()
{
   switch(InpSmaAppliedPrice)
   {
      case PRICE_OPEN: return "open";
      case PRICE_HIGH: return "high";
      case PRICE_LOW: return "low";
      case PRICE_MEDIAN: return "median";
      case PRICE_TYPICAL: return "typical";
      case PRICE_WEIGHTED: return "weighted";
   }
   return "close";
}

double AppliedPrice(const MqlRates &bar)
{
   switch(InpSmaAppliedPrice)
   {
      case PRICE_OPEN: return bar.open;
      case PRICE_HIGH: return bar.high;
      case PRICE_LOW: return bar.low;
      case PRICE_MEDIAN: return (bar.high + bar.low) / 2.0;
      case PRICE_TYPICAL: return (bar.high + bar.low + bar.close) / 3.0;
      case PRICE_WEIGHTED: return (bar.high + bar.low + 2.0 * bar.close) / 4.0;
   }
   return bar.close;
}

string Number(const double value)
{
   return DoubleToString(value, 10);
}

string SmaJson(const MqlRates &rates[], const int shift, const int period, const int available)
{
   if(shift + period > available) return "null";
   double sum = 0.0;
   for(int i = shift; i < shift + period; i++)
   {
      double price = AppliedPrice(rates[i]);
      if(!MathIsValidNumber(price)) return "null";
      sum += price;
   }
   if(!MathIsValidNumber(sum)) return "null";
   return Number(sum / period);
}

long CaptureSlot(const datetime minuteOpen)
{
   return (long)minuteOpen / ((long)InpCaptureIntervalMinutes * 60);
}

bool BuildBars(string &json)
{
   json = "[";
   ArrayResize(CurrentBarKeys, 0);
   ArrayResize(CurrentBarItems, 0);
   HistoryComplete = true;
   int emitted = 0;
   for(int f = 0; f < ArraySize(Frames); f++)
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int wanted = InpClosedBarsPerTimeframe + 1;
      if(!NeedBaseline && PreviousOpen[f] > 0)
      {
         int elapsed = iBarShift(Symbol(), Frames[f], PreviousOpen[f], true);
         if(elapsed < 0 || elapsed > 497)
         {
            NeedBaseline = true;
            return false; // The next timer tick retries with the configured baseline depth.
         }
         wanted = MathMax(3, elapsed + 3);
      }
      int copied = CopyRates(Symbol(), Frames[f], 0, wanted + 74, rates);
      if(copied < 2) return false; // Wait for all timeframes before publishing.
      // MT4 refreshes lower timeframes lazily, so CopyRates can return the series as it was at the previous
      // capture. Defer until the newest bar reaches the current M1 bar's slot, but give up after 90 seconds.
      if(Frames[f] == PERIOD_M5 || Frames[f] == PERIOD_M15)
      {
         datetime m1Now = iTime(Symbol(), PERIOD_M1, 0);
         int frameSeconds = PeriodSeconds(Frames[f]);
         if(m1Now > 0 && rates[0].time < m1Now - (m1Now % frameSeconds))
         {
            if(LagSince == 0) LagSince = GetTickCount();
            if((uint)(GetTickCount() - LagSince) < 90000) return false;
            Print("FX Analyzer: ", FrameNames[f], " history is still behind after 90s; capturing as is.");
         }
      }
      CandidateOpen[f] = rates[0].time;
      int count = MathMin(copied, wanted);
      if(count < wanted) HistoryComplete = false;
      for(int shift = 0; shift < count; shift++)
      {
         datetime opened;
         if(!BrokerToUtc(rates[shift].time, opened)) return false;
         if(!MathIsValidNumber(rates[shift].open) || !MathIsValidNumber(rates[shift].high) ||
            !MathIsValidNumber(rates[shift].low) || !MathIsValidNumber(rates[shift].close)) return false;
         if(rates[shift].low > MathMin(rates[shift].open, rates[shift].close) ||
            rates[shift].high < MathMax(rates[shift].open, rates[shift].close)) return false;
         if(emitted++ > 0) json += ",";
         int itemStart = StringLen(json);
         json += "{\"timeframe\":" + JsonString(FrameNames[f]) + ",\"open_time\":" + JsonString(IsoUtc(opened));
         json += ",\"is_closed\":" + (shift > 0 ? "true" : "false");
         json += ",\"open\":" + Number(rates[shift].open) + ",\"high\":" + Number(rates[shift].high);
         json += ",\"low\":" + Number(rates[shift].low) + ",\"close\":" + Number(rates[shift].close);
         json += ",\"sma21\":" + SmaJson(rates, shift, 21, copied) + ",\"sma75\":" + SmaJson(rates, shift, 75, copied) + "}";
         ArrayResize(CurrentBarKeys, emitted);
         ArrayResize(CurrentBarItems, emitted);
         CurrentBarKeys[emitted - 1] = FrameNames[f] + "|" + IsoUtc(opened);
         CurrentBarItems[emitted - 1] = StringSubstr(json, itemStart);
      }
   }
   json += "]";
   return true;
}

bool IsArrow(const int kind)
{
   return kind == OBJ_ARROW || kind == OBJ_ARROW_UP || kind == OBJ_ARROW_DOWN ||
          kind == OBJ_ARROW_BUY || kind == OBJ_ARROW_SELL || kind == OBJ_ARROW_THUMB_UP ||
          kind == OBJ_ARROW_THUMB_DOWN || kind == OBJ_ARROW_STOP || kind == OBJ_ARROW_CHECK ||
          kind == OBJ_ARROW_LEFT_PRICE || kind == OBJ_ARROW_RIGHT_PRICE;
}

bool BuildObjects(string &json)
{
   string names[];
   ArrayResize(CurrentObjectNames, 0);
   ArrayResize(CurrentObjectItems, 0);
   int total = ObjectsTotal(0, 0, -1), count = 0;
   for(int i = 0; i < total; i++)
   {
      string name = ObjectName(0, i, 0, -1);
      if(name == "") return false;
      if(FxOwnsDrawing(name)) continue;
      int kind = (int)ObjectGetInteger(0, name, OBJPROP_TYPE);
      if(kind != OBJ_HLINE && kind != OBJ_TREND && !IsArrow(kind)) continue;
      if(count >= 1000) return false; // Never silently truncate a full object snapshot.
      ArrayResize(names, count + 1);
      names[count++] = name;
   }
   // String arrays cannot be ArraySort'ed in MQL4.
   for(int a = 1; a < count; a++)
   {
      string key = names[a];
      int b = a - 1;
      while(b >= 0 && StringCompare(names[b], key) > 0) { names[b + 1] = names[b]; b--; }
      names[b + 1] = key;
   }
   json = "[";
   for(int n = 0; n < count; n++)
   {
      string name = names[n], description;
      long kind;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, kind) ||
         !ObjectGetString(0, name, OBJPROP_TEXT, 0, description)) return false;
      if(StringLen(description) > 8000) return false;
      string objectKind = "arrow";
      if(kind == OBJ_HLINE) objectKind = "horizontal_line";
      if(kind == OBJ_TREND) objectKind = "trend_line";
      if(n > 0) json += ",";
      int itemStart = StringLen(json);
      json += "{\"name\":" + JsonString(name) + ",\"kind\":" + JsonString(objectKind);
      json += ",\"description\":" + JsonString(description) + ",\"anchors\":[";
      int points = (kind == OBJ_TREND ? 2 : 1);
      for(int p = 0; p < points; p++)
      {
         double price;
         if(!ObjectGetDouble(0, name, OBJPROP_PRICE, p, price) || !MathIsValidNumber(price)) return false;
         if(p > 0) json += ",";
         json += "{\"price\":" + Number(price);
         if(kind != OBJ_HLINE)
         {
            long brokerTime;
            datetime utc;
            if(!ObjectGetInteger(0, name, OBJPROP_TIME, p, brokerTime) || !BrokerToUtc((datetime)brokerTime, utc)) return false;
            json += ",\"time\":" + JsonString(IsoUtc(utc));
         }
         json += "}";
      }
      json += "]";
      if(kind == OBJ_TREND)
      {
         long ray;
         if(!ObjectGetInteger(0, name, OBJPROP_RAY_RIGHT, 0, ray)) return false;
         json += ",\"ray_right\":" + (ray != 0 ? "true" : "false");
      }
      if(IsArrow((int)kind))
      {
         string direction = "unknown";
         if(kind == OBJ_ARROW_BUY || (InpUpDownArrowsAsTradeDirections && kind == OBJ_ARROW_UP)) direction = "buy";
         if(kind == OBJ_ARROW_SELL || (InpUpDownArrowsAsTradeDirections && kind == OBJ_ARROW_DOWN)) direction = "sell";
         if(StringFind(name, CandidatePrefix) == 0) json += ",\"record_kind\":\"candidate\"";
         json += ",\"direction\":" + JsonString(direction);
      }
      json += "}"; // Never infer an actual fill or the entry decision timeframe.
      ArrayResize(CurrentObjectNames, n + 1);
      ArrayResize(CurrentObjectItems, n + 1);
      CurrentObjectNames[n] = name;
      CurrentObjectItems[n] = StringSubstr(json, itemStart);
   }
   json += "]";
   return true;
}


int FindKey(const string &keys[], const string key)
{
   for(int i = 0; i < ArraySize(keys); i++) if(keys[i] == key) return i;
   return -1;
}

string ChangedItems(const string &keys[], const string &items[], const string &oldKeys[], const string &oldItems[])
{
   string json = "[";
   int count = 0;
   for(int i = 0; i < ArraySize(keys); i++)
   {
      int old = FindKey(oldKeys, keys[i]);
      if(!NeedBaseline && old >= 0 && oldItems[old] == items[i]) continue;
      if(count++ > 0) json += ",";
      json += items[i];
   }
   return json + "]";
}

string DeletedObjects()
{
   string json = "[";
   int count = 0;
   if(!NeedBaseline)
      for(int i = 0; i < ArraySize(PreviousObjectNames); i++)
         if(FindKey(CurrentObjectNames, PreviousObjectNames[i]) < 0)
         {
            if(count++ > 0) json += ",";
            json += JsonString(PreviousObjectNames[i]);
         }
   return json + "]";
}

string ConfigVersion()
{
   string value = AppliedPriceName() + "|" + IntegerToString(InpBrokerUtcOffsetMinutes) + "|" + InpOffsetSchedule;
   ulong hash = 0xCBF29CE484222325;
   for(int i = 0; i < StringLen(value); i++) { hash ^= StringGetCharacter(value, i); hash *= 0x100000001B3; }
   return StringFormat("%016I64X", hash);
}

bool WriteBytes(const string path, const char &bytes[])
{
   int handle = FileOpen(path, FILE_COMMON | FILE_BIN | FILE_WRITE);
   if(handle == INVALID_HANDLE) return false;
   uint written = FileWriteArray(handle, bytes, 0, ArraySize(bytes));
   FileFlush(handle);
   FileClose(handle);
   return written == (uint)ArraySize(bytes);
}

bool NextSequence()
{
   if(Sequence >= 8999999999999999) return false;
   long next = Sequence + 1;
   string temp = BaseFolder + "\\sequence.tmp";
   int handle = FileOpen(temp, FILE_COMMON | FILE_BIN | FILE_WRITE);
   if(handle == INVALID_HANDLE) return false;
   uint written = FileWriteLong(handle, next);
   FileFlush(handle);
   FileClose(handle);
   if(written != 8 || !FileMove(temp, FILE_COMMON, BaseFolder + "\\sequence.bin", FILE_COMMON | FILE_REWRITE)) return false;
   Sequence = next;
   return true;
}

int QueueFiles()
{
   string name;
   long search = FileFindFirst(OutboxFolder + "\\*.json", name, FILE_COMMON);
   if(search == INVALID_HANDLE) return 0;
   int count = 0;
   do { count++; } while(FileFindNext(search, name));
   FileFindClose(search);
   return count;
}

void CleanReceipts()
{
   string name;
   long search = FileFindFirst(ReceiptFolder + "\\*.ack", name, FILE_COMMON);
   if(search == INVALID_HANDLE) return;
   int checked = 0;
   do
   {
      if(++checked > 50) break;
      string stem = StringSubstr(name, 0, StringLen(name) - 4);
      if(StringLen(stem) != 20 || !SafeKey(stem)) continue;
      int handle = FileOpen(ReceiptFolder + "\\" + name, FILE_COMMON | FILE_READ | FILE_TXT | FILE_ANSI);
      if(handle == INVALID_HANDLE) continue;
      string result = FileReadString(handle);
      FileClose(handle);
      if(result != "ok") continue;
      string queued = OutboxFolder + "\\" + stem + ".json";
      if(!FileIsExist(queued, FILE_COMMON) || FileDelete(queued, FILE_COMMON))
         FileDelete(ReceiptFolder + "\\" + name, FILE_COMMON);
   } while(FileFindNext(search, name));
   FileFindClose(search);
   // Keep only still-pending request IDs in memory.
   for(int i = ArraySize(HandledRequests) - 1; i >= 0; i--)
      if(!FileIsExist(RequestFolder + "\\" + HandledRequests[i] + ".req", FILE_COMMON))
      {
         for(int j = i; j < ArraySize(HandledRequests) - 1; j++) HandledRequests[j] = HandledRequests[j + 1];
         ArrayResize(HandledRequests, ArraySize(HandledRequests) - 1);
      }
}

int ReadRequests(string &ids[], bool &baseline)
{
   ArrayResize(ids, 0);
   baseline = false;
   string name;
   long search = FileFindFirst(RequestFolder + "\\*.req", name, FILE_COMMON);
   if(search == INVALID_HANDLE) return 0;
   int count = 0;
   do
   {
      if(count >= 32) break;
      string id = StringSubstr(name, 0, StringLen(name) - 4);
      if(!SafeKey(id) || FindKey(HandledRequests, id) >= 0) continue;
      int handle = FileOpen(RequestFolder + "\\" + name, FILE_COMMON | FILE_READ | FILE_TXT | FILE_ANSI);
      if(handle == INVALID_HANDLE) continue;
      long expires = StringToInteger(FileReadString(handle));
      string mode = FileReadString(handle);
      long issued = StringToInteger(FileReadString(handle));
      FileClose(handle);
      long now = (long)TimeGMT();
      if(expires < now || issued > now || expires - issued > 60 || (mode != "delta" && mode != "baseline")) continue;
      if(mode == "baseline") baseline = true;
      ArrayResize(ids, count + 1);
      ids[count++] = id;
   } while(FileFindNext(search, name));
   FileFindClose(search);
   return count;
}

bool InitQueue()
{
   FolderCreate("FxAnalyzer", FILE_COMMON);
   FolderCreate("FxAnalyzer\\" + InpSourceId, FILE_COMMON);
   BaseFolder = "FxAnalyzer\\" + InpSourceId + "\\" + InpChartKey;
   FolderCreate(BaseFolder, FILE_COMMON);
   OutboxFolder = BaseFolder + "\\outbox";
   RejectedFolder = BaseFolder + "\\rejected";
   RequestFolder = BaseFolder + "\\requests";
   ReceiptFolder = BaseFolder + "\\receipts";
   FolderCreate(OutboxFolder, FILE_COMMON);
   FolderCreate(RejectedFolder, FILE_COMMON);
   FolderCreate(RequestFolder, FILE_COMMON);
   FolderCreate(ReceiptFolder, FILE_COMMON);
   LockHandle = FileOpen(BaseFolder + "\\instance.lock", FILE_COMMON | FILE_BIN | FILE_READ | FILE_WRITE);
   if(LockHandle == INVALID_HANDLE) return false;
   string sequenceFile = BaseFolder + "\\sequence.bin";
   if(FileIsExist(sequenceFile, FILE_COMMON))
   {
      int handle = FileOpen(sequenceFile, FILE_COMMON | FILE_BIN | FILE_READ);
      if(handle == INVALID_HANDLE) return false;
      if(FileSize(handle) != 8) { FileClose(handle); return false; }
      Sequence = FileReadLong(handle);
      FileClose(handle);
      if(Sequence < 0 || Sequence >= 8999999999999999) return false;
   }
   else if(QueueFiles() > 0) return false;
   return true;
}

bool Capture(const string &requests[])
{
   int queued = QueueFiles();
   if(queued >= InpMaxQueuedSnapshots && (!NeedBaseline || queued >= InpMaxQueuedSnapshots + 1)) return false;
   string bars, objects;
   if(!BuildBars(bars) || !BuildObjects(objects)) return false;
   datetime captured = TimeGMT(), minuteUtc, tickUtc;
   if(!BrokerToUtc(CandidateOpen[0], minuteUtc) || minuteUtc > captured) return false;
   datetime tick = (datetime)MarketInfo(Symbol(), MODE_TIME);
   string tickJson = "null";
   if(tick > 0)
   {
      if(!BrokerToUtc(tick, tickUtc) || tickUtc > captured) return false;
      tickJson = JsonString(IsoUtc(tickUtc));
   }
   if(!NextSequence()) return false;
   string eventId = InpChartKey + "-" + StringFormat("%I64d", Sequence);
   string stream = NeedBaseline ? eventId : StreamId;
   string json = "{\"schema_version\":2,\"source_id\":" + JsonString(InpSourceId) + ",\"chart_id\":" + JsonString(InpChartKey);
   json += ",\"symbol\":" + JsonString(Symbol()) + ",\"event_id\":" + JsonString(eventId);
   json += ",\"event_sequence\":" + StringFormat("%I64d", Sequence) + ",\"stream_id\":" + JsonString(stream);
   json += ",\"previous_event_id\":" + (NeedBaseline ? "null" : JsonString(PreviousEventId));
   json += ",\"mode\":" + JsonString(NeedBaseline ? "baseline" : "delta") + ",\"captured_at\":" + JsonString(IsoUtc(captured));
   json += ",\"chart_timeframe\":" + JsonString(StringSubstr(EnumToString((ENUM_TIMEFRAMES)Period()), 7));
   json += ",\"sma_applied_price\":" + JsonString(AppliedPriceName()) + ",\"settings_version\":" + JsonString(SettingsVersion);
   json += ",\"request_ids\":[";
   for(int r = 0; r < ArraySize(requests); r++) { if(r > 0) json += ","; json += JsonString(requests[r]); }
   json += "],\"bars_upsert\":" + ChangedItems(CurrentBarKeys, CurrentBarItems, PreviousBarKeys, PreviousBarItems);
   json += ",\"objects_upsert\":" + ChangedItems(CurrentObjectNames, CurrentObjectItems, PreviousObjectNames, PreviousObjectItems);
   json += ",\"objects_delete\":" + DeletedObjects();
   json += ",\"observation_status\":{\"connected\":true,\"history_complete\":" + (HistoryComplete ? "true" : "false") + ",\"last_tick_at\":" + tickJson + "}}";
   char bytes[];
   int size = StringToCharArray(json, bytes, 0, WHOLE_ARRAY, CP_UTF8);
   if(size <= 1 || size - 1 > MAX_PAYLOAD) return false;
   ArrayResize(bytes, size - 1);
   string filename = OutboxFolder + "\\" + StringFormat("%020I64d.json", Sequence);
   string temp = filename + ".part";
   if(!WriteBytes(temp, bytes)) { FileDelete(temp, FILE_COMMON); return false; }
   if(!FileMove(temp, FILE_COMMON, filename, FILE_COMMON)) { FileDelete(temp, FILE_COMMON); return false; }
   // Advance comparison state only after the durable file has been published.
   ArrayResize(PreviousBarKeys, ArraySize(CurrentBarKeys));
   ArrayResize(PreviousBarItems, ArraySize(CurrentBarItems));
   ArrayCopy(PreviousBarKeys, CurrentBarKeys);
   ArrayCopy(PreviousBarItems, CurrentBarItems);
   ArrayResize(PreviousObjectNames, ArraySize(CurrentObjectNames));
   ArrayResize(PreviousObjectItems, ArraySize(CurrentObjectItems));
   ArrayCopy(PreviousObjectNames, CurrentObjectNames);
   ArrayCopy(PreviousObjectItems, CurrentObjectItems);
   ArrayCopy(PreviousOpen, CandidateOpen);
   for(int r = 0; r < ArraySize(requests); r++)
   {
      int n = ArraySize(HandledRequests);
      ArrayResize(HandledRequests, n + 1);
      HandledRequests[n] = requests[r];
   }
   PreviousEventId = eventId;
   StreamId = stream;
   NeedBaseline = false;
   ForceCapture = false;
   LagSince = 0;
   LastCaptureSlot = CaptureSlot(minuteUtc);
   return true;
}

int OnInit()
{
   if(InpForecastCellWidth < 12 || InpForecastCellWidth > 200 ||
      InpForecastCellHeight < 10 || InpForecastCellHeight > 100 ||
      InpForecastHeaderSize < 1 || InpForecastHeaderSize > 72 ||
      InpForecastArrowSize < 1 || InpForecastArrowSize > 72 ||
      InpForecastTransparency < 0 || InpForecastTransparency > 100 ||
      StringLen(InpForecastHeaderFont) == 0 || StringLen(InpForecastArrowFont) == 0)
   {
      Print("FX Analyzer: invalid forecast panel dimensions or fonts.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!SafeKey(InpSourceId) || !SafeKey(InpChartKey) || InpBrokerUtcOffsetMinutes < -840 || InpBrokerUtcOffsetMinutes > 840 ||
      InpClosedBarsPerTimeframe < 1 || InpClosedBarsPerTimeframe > 499 || InpPollSeconds < 1 || InpPollSeconds > 10 ||
      InpMaxQueuedSnapshots < 1 || InpMaxQueuedSnapshots > 10000 || InpCaptureIntervalMinutes < 1)
   { Print("FX Analyzer: invalid inputs; set broker UTC offset explicitly (minutes)."); return INIT_PARAMETERS_INCORRECT; }
   bool supported = false;
   ArrayResize(PreviousOpen, ArraySize(Frames));
   ArrayResize(CandidateOpen, ArraySize(Frames));
   ArrayInitialize(PreviousOpen, 0);
   for(int f = 0; f < ArraySize(Frames); f++) if(Period() == Frames[f]) supported = true;
   if(!supported || IsTesting() || !LoadOffsetSchedule()) return INIT_PARAMETERS_INCORRECT;
   SettingsVersion = ConfigVersion();
   if(!InitQueue()) { Print("FX Analyzer: check shared-folder access, sequence and duplicate chart keys."); return INIT_FAILED; }
   if(!EventSetTimer(InpPollSeconds)) return INIT_FAILED;
   // Parameter changes must reapply the current drawing revision with the new display settings.
   FxAppliedRevision = "";
   FileDelete(BaseFolder + "\\drawings\\applied.txt", FILE_COMMON);
   Print("FX Analyzer v2 ready. FILE_COMMON: ", TerminalInfoString(TERMINAL_COMMONDATA_PATH), "\\Files\\", BaseFolder);
   return INIT_SUCCEEDED;
}

void OnTimer()
{
   ApplySubPcCandidate();
   FxUpdateForecast(BaseFolder + "\\forecast.tsv", BaseFolder + "\\forecast-codex.tsv");
   if(FxApplyInbox()) DrawingErrorSeen = false;
   else if(!DrawingErrorSeen)
   {
      Print("FX Analyzer: drawing projection pending; check symbol, chart objects and disk.");
      DrawingErrorSeen = true;
   }
   CleanReceipts();
   string requests[];
   bool baseline = false;
   int requested = ReadRequests(requests, baseline);
   if(baseline) NeedBaseline = true;
   datetime minuteOpen = iTime(Symbol(), PERIOD_M1, 0), minuteUtc;
   bool periodicDue = minuteOpen > 0 && BrokerToUtc(minuteOpen, minuteUtc) && CaptureSlot(minuteUtc) > LastCaptureSlot;
   bool due = ForceCapture || NeedBaseline || requested > 0 || periodicDue;
   // No object scanning or market-history copying on idle timer ticks.
   if(!due || !IsConnected()) return;
   uint now = GetTickCount();
   if(Capture(requests)) CaptureErrorSeen = false;
   else if(!CaptureErrorSeen || (uint)(now - LastWarningAt) >= 30000)
   {
      Print("FX Analyzer: capture deferred; check history, UTC, disk and queue.");
      CaptureErrorSeen = true;
      LastWarningAt = now;
   }
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   // A timeframe switch reinitialises the EA on the same chart: keep the panel (as on the main PC).
   if(reason != REASON_CHARTCHANGE) FxClearForecast();
   if(LockHandle != INVALID_HANDLE) { FileClose(LockHandle); LockHandle = INVALID_HANDLE; }
}
