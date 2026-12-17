#property strict
#property version "1.004"
#property description "Places the FX Analyzer AI traders' orders on a DEMO account (Claude = magic 2601, Codex = 2602)."

// Runs on one chart of a second MT4 logged in to a demo account (2026-12-06). It talks to the FX Analyzer
// container only through files in Common\Files\FxAnalyzer\trade (the same junction as the collector):
//   commands\*.txt  -> one tab-separated line from the server (place / cancel / close / modify); v1.002: not .cmd, which MT4 refuses (error 5002)
//   receipts\*.txt  <- "ok\t<ticket>" | "error\t<code>\t<text>" | "gone"
//   report.tsv      <- account, quotes and every order of the AI magics (live and recent history), times in UTC
// Safety: nothing is sent unless the account is a demo account; only orders with the allowed magic numbers are
// touched; commands older than InpMaxCommandAgeSeconds are refused; lots are capped by InpMaxLots.
// v1.003 (2026-12-06): refuses a limit/stop whose price has been passed (price_passed); orders carry MT4's own expiry;
// own weekend clean-up before Saturday 05:00 JST. Both are safety nets for when the server is down.
// v1.004 (2026-12-17): "modify" moves the stop of an open position, only to the side where less is lost. The target never changes.

input string InpFolder = "FxAnalyzer\\trade";
input string InpMagics = "2601,2602";              // Claude, Codex
input string InpSymbols = "GOLD#,USDJPY#,GBPUSD#"; // quotes sent with every report
input int InpTimerSeconds = 2;
input int InpReportSeconds = 10;
input int InpHistoryDays = 21;
input int InpMaxCommandAgeSeconds = 600;
input int InpSlippagePoints = 50;
input double InpMaxLots = 5.0;
input int InpWeekendMinutes = 7; // own weekend clean-up this many minutes before Sat 05:00 JST (server: 10)

// MT4 once saved the text inputs of this EA as empty when it was closed (2026-12-17). Empty therefore means the default.
string Folder = "FxAnalyzer\\trade";
int Magics[];
string Symbols[];
datetime LastReport = 0;
int OffsetSeconds = 0;     // server time minus UTC
bool OffsetKnown = false;
uint LastTickMs = 0;
string LastProblem = "";
string DiagFind = "not_run", DiagOpen = "", DiagBranch = ""; // v1.001: why commands are (not) picked up

void Problem(string text)
{
   if(text == LastProblem) return;
   LastProblem = text;
   if(text != "") Print("FxAiTrader: ", text);
}

bool IsDemoAccount()
{
   return IsDemo() && AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO;
}

bool AllowedMagic(int magic)
{
   for(int i = 0; i < ArraySize(Magics); i++)
      if(Magics[i] == magic) return true;
   return false;
}

// Broker server time: GMT+2, GMT+3 while the United States keeps summer time. Used until a tick shows the real offset.
int FallbackOffset()
{
   datetime utc = TimeGMT();
   MqlDateTime t;
   TimeToStruct(utc, t);
   datetime march = StringToTime(IntegerToString(t.year) + ".03.01 07:00");
   datetime november = StringToTime(IntegerToString(t.year) + ".11.01 06:00");
   MqlDateTime m, n;
   TimeToStruct(march, m);
   TimeToStruct(november, n);
   datetime start = march + ((7 - m.day_of_week) % 7 + 7) * 86400; // second Sunday of March
   datetime end = november + ((7 - n.day_of_week) % 7) * 86400;     // first Sunday of November
   return (utc >= start && utc < end) ? 3 * 3600 : 2 * 3600;
}

void UpdateOffset()
{
   if(LastTickMs != 0 && GetTickCount() - LastTickMs < 60000)
   {
      long diff = (long)TimeCurrent() - (long)TimeGMT();
      OffsetSeconds = (int)(MathRound(diff / 900.0) * 900);
      OffsetKnown = true;
   }
   else if(!OffsetKnown)
      OffsetSeconds = FallbackOffset();
}

long ToUtc(datetime serverTime)
{
   return serverTime > 0 ? (long)serverTime - OffsetSeconds : 0;
}

string Num(double value, int digits)
{
   return DoubleToString(value, digits);
}

bool WriteText(string path, string text)
{
   string temp = path + ".tmp";
   int handle = FileOpen(temp, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(handle == INVALID_HANDLE) return false;
   FileWriteString(handle, text);
   FileClose(handle);
   return FileMove(temp, FILE_COMMON, path, FILE_COMMON | FILE_REWRITE);
}

string OrderLine(bool live)
{
   int digits = (int)MarketInfo(OrderSymbol(), MODE_DIGITS);
   return "order\t" + (live ? "live" : "hist") + "\t" + IntegerToString(OrderTicket()) + "\t" +
          IntegerToString(OrderMagicNumber()) + "\t" + OrderComment() + "\t" + IntegerToString(OrderType()) + "\t" +
          OrderSymbol() + "\t" + Num(OrderLots(), 2) + "\t" + Num(OrderOpenPrice(), digits) + "\t" +
          Num(OrderStopLoss(), digits) + "\t" + Num(OrderTakeProfit(), digits) + "\t" +
          IntegerToString(ToUtc(OrderOpenTime())) + "\t" + IntegerToString(ToUtc(OrderCloseTime())) + "\t" +
          Num(OrderClosePrice(), digits) + "\t" + Num(OrderProfit(), 2) + "\t" + Num(OrderSwap(), 2) + "\t" +
          Num(OrderCommission(), 2) + "\n";
}

string SymbolLine(string symbol)
{
   SymbolSelect(symbol, true);
   int digits = (int)MarketInfo(symbol, MODE_DIGITS);
   return "symbol\t" + symbol + "\t" + Num(MarketInfo(symbol, MODE_BID), digits) + "\t" +
          Num(MarketInfo(symbol, MODE_ASK), digits) + "\t" + DoubleToString(MarketInfo(symbol, MODE_POINT), 8) + "\t" +
          IntegerToString(digits) + "\t" + DoubleToString(MarketInfo(symbol, MODE_STOPLEVEL), 0) + "\t" +
          DoubleToString(MarketInfo(symbol, MODE_TICKVALUE), 8) + "\t" + DoubleToString(MarketInfo(symbol, MODE_TICKSIZE), 8) +
          "\t" + Num(MarketInfo(symbol, MODE_MINLOT), 2) + "\t" + Num(MarketInfo(symbol, MODE_LOTSTEP), 2) + "\n";
}

void WriteReport()
{
   string text = "account\t" + (IsDemoAccount() ? "demo" : "real") + "\t" + AccountCurrency() + "\t" +
                 Num(AccountBalance(), 2) + "\t" + Num(AccountEquity(), 2) + "\t" + IntegerToString((long)TimeGMT()) +
                 "\t" + IntegerToString(OffsetSeconds) + "\t1.004\t" + (IsTradeAllowed() ? "1" : "0") + "\t" +
                 (IsConnected() ? "1" : "0") + "\n";
   text += "diag\t" + DiagBranch + "\t" + DiagFind + "\t" + DiagOpen + "\n";
   for(int i = 0; i < ArraySize(Symbols); i++)
      text += SymbolLine(Symbols[i]);
   for(int i = 0; i < OrdersTotal(); i++)
      if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES) && AllowedMagic(OrderMagicNumber()))
         text += OrderLine(true);
   datetime since = TimeCurrent() - InpHistoryDays * 86400;
   for(int i = OrdersHistoryTotal() - 1; i >= 0; i--)
      if(OrderSelect(i, SELECT_BY_POS, MODE_HISTORY) && AllowedMagic(OrderMagicNumber()) && OrderCloseTime() >= since)
         text += OrderLine(false);
   if(WriteText(Folder + "\\report.tsv", text))
      LastReport = TimeLocal();
}

// The order this server id refers to: comment starts with the id (MT4 may append "[sl]" / "[tp]").
bool FindOrder(string orderId, int magic, int pool)
{
   int total = pool == MODE_TRADES ? OrdersTotal() : OrdersHistoryTotal();
   for(int i = total - 1; i >= 0; i--)
      if(OrderSelect(i, SELECT_BY_POS, pool) && OrderMagicNumber() == magic)
      {
         string comment = OrderComment();
         if(comment == orderId || StringFind(comment, orderId + "[") == 0 || StringFind(comment, orderId + " ") == 0)
            return true;
      }
   return false;
}

string Place(string &cells[])
{
   // place <orderId> <magic> <symbol> <buy|sell> <price> <sl> <tp|0> <riskMoney> <limit|stop|any> <expiresUtc> <issuedUtc>
   // (servers before aitrade14: no entry cell)
   if(ArraySize(cells) < 11) return "error\tbad_command\t";
   string entry = ArraySize(cells) >= 12 ? cells[9] : "any";
   long expiresUtc = StringToInteger(cells[ArraySize(cells) >= 12 ? 10 : 9]);
   string orderId = cells[1], symbol = cells[3], side = cells[4];
   int magic = (int)StringToInteger(cells[2]);
   if(!AllowedMagic(magic)) return "error\tmagic_not_allowed\t";
   if(FindOrder(orderId, magic, MODE_TRADES) || FindOrder(orderId, magic, MODE_HISTORY))
      return "ok\t" + IntegerToString(OrderTicket()); // sent before (e.g. the receipt was lost)
   if(!SymbolSelect(symbol, true)) return "error\tsymbol_missing\t" + symbol;
   RefreshRates();
   int digits = (int)MarketInfo(symbol, MODE_DIGITS);
   double point = MarketInfo(symbol, MODE_POINT);
   double bid = MarketInfo(symbol, MODE_BID), ask = MarketInfo(symbol, MODE_ASK);
   double price = NormalizeDouble(StringToDouble(cells[5]), digits);
   double sl = NormalizeDouble(StringToDouble(cells[6]), digits);
   double tp = NormalizeDouble(StringToDouble(cells[7]), digits);
   double risk = StringToDouble(cells[8]);
   if(bid <= 0 || ask <= 0 || price <= 0 || sl <= 0) return "error\tbad_price\t";
   int type;
   if(side == "buy") type = price < ask ? OP_BUYLIMIT : OP_BUYSTOP;
   else if(side == "sell") type = price > bid ? OP_SELLLIMIT : OP_SELLSTOP;
   else return "error\tbad_side\t";
   // The trader chose a limit or a stop; if the price has passed its level meanwhile, refuse instead of flipping it.
   bool isLimit = type == OP_BUYLIMIT || type == OP_SELLLIMIT;
   if((entry == "limit" && !isLimit) || (entry == "stop" && isLimit)) return "error\tprice_passed\t";
   double gap = MarketInfo(symbol, MODE_STOPLEVEL) * point;
   double current = side == "buy" ? ask : bid;
   if(MathAbs(price - current) <= gap || MathAbs(price - sl) <= gap || (tp > 0 && MathAbs(tp - price) <= gap))
      return "error\ttoo_close_to_price\t";
   if((side == "buy" && sl >= price) || (side == "sell" && sl <= price)) return "error\tstop_on_wrong_side\t";
   double tickSize = MarketInfo(symbol, MODE_TICKSIZE), tickValue = MarketInfo(symbol, MODE_TICKVALUE);
   double step = MarketInfo(symbol, MODE_LOTSTEP), minLot = MarketInfo(symbol, MODE_MINLOT);
   double maxLot = MathMin(MarketInfo(symbol, MODE_MAXLOT), InpMaxLots);
   if(tickSize <= 0 || tickValue <= 0 || step <= 0 || risk <= 0) return "error\tno_lot_info\t";
   double lossPerLot = MathAbs(price - sl) / tickSize * tickValue;
   double lots = MathFloor(risk / lossPerLot / step) * step;
   if(lots < minLot)
   {
      if(minLot * lossPerLot > risk * 1.5) return "error\trisk_too_small\t" + DoubleToString(minLot * lossPerLot, 2);
      lots = minLot;
   }
   lots = NormalizeDouble(MathMin(lots, maxLot), 2);
   // MT4's own expiry (server time) as a safety net behind the server's cancel; brokers want it 10+ minutes ahead.
   datetime expiry = 0;
   if(expiresUtc > 0 && expiresUtc + OffsetSeconds > (long)TimeCurrent() + 11 * 60)
      expiry = (datetime)(expiresUtc + OffsetSeconds);
   int ticket = OrderSend(symbol, type, lots, price, InpSlippagePoints, sl, tp, orderId, magic, expiry, clrNONE);
   int code = ticket < 0 ? GetLastError() : 0;
   if(ticket < 0 && code == ERR_TRADE_EXPIRATION_DENIED && expiry != 0)
   {
      ticket = OrderSend(symbol, type, lots, price, InpSlippagePoints, sl, tp, orderId, magic, 0, clrNONE);
      code = ticket < 0 ? GetLastError() : 0;
   }
   if(ticket < 0)
      return "error\t" + IntegerToString(code) + "\tOrderSend failed";
   return "ok\t" + IntegerToString(ticket);
}

string Cancel(string &cells[], bool close)
{
   if(ArraySize(cells) < 3) return "error\tbad_command\t";
   string orderId = cells[1];
   int magic = (int)StringToInteger(cells[2]);
   if(!AllowedMagic(magic)) return "error\tmagic_not_allowed\t";
   if(!FindOrder(orderId, magic, MODE_TRADES)) return "gone";
   int ticket = OrderTicket(), type = OrderType();
   if(type > OP_SELL)
      return OrderDelete(ticket) ? "ok\t" + IntegerToString(ticket) : "error\t" + IntegerToString(GetLastError()) + "\tdelete";
   if(!close) return "gone"; // already filled: the server sees the fill in the report
   RefreshRates();
   double price = type == OP_BUY ? MarketInfo(OrderSymbol(), MODE_BID) : MarketInfo(OrderSymbol(), MODE_ASK);
   if(OrderClose(ticket, OrderLots(), price, InpSlippagePoints, clrNONE)) return "ok\t" + IntegerToString(ticket);
   return "error\t" + IntegerToString(GetLastError()) + "\tclose";
}

// modify <orderId> <magic> <new stop> <issuedUtc>
string MoveStop(string &cells[])
{
   if(ArraySize(cells) < 5) return "error\tbad_command\t";
   string orderId = cells[1];
   int magic = (int)StringToInteger(cells[2]);
   if(!AllowedMagic(magic)) return "error\tmagic_not_allowed\t";
   if(!FindOrder(orderId, magic, MODE_TRADES)) return "gone";
   int ticket = OrderTicket(), type = OrderType();
   if(type > OP_SELL) return "error\tnot_filled\t";
   string symbol = OrderSymbol();
   RefreshRates();
   int digits = (int)MarketInfo(symbol, MODE_DIGITS);
   double point = MarketInfo(symbol, MODE_POINT);
   double bid = MarketInfo(symbol, MODE_BID), ask = MarketInfo(symbol, MODE_ASK);
   double sl = NormalizeDouble(StringToDouble(cells[3]), digits), old = OrderStopLoss();
   if(bid <= 0 || ask <= 0 || sl <= 0) return "error\tbad_price\t";
   if(old > 0 && MathAbs(sl - old) < point / 2) return "ok\t" + IntegerToString(ticket); // done before (e.g. the receipt was lost)
   if(old > 0 && (type == OP_BUY ? sl < old : sl > old)) return "error\tstop_not_tighter\t";
   double gap = MathMax(MarketInfo(symbol, MODE_STOPLEVEL), MarketInfo(symbol, MODE_FREEZELEVEL)) * point;
   if(type == OP_BUY ? bid - sl <= gap : sl - ask <= gap) return "error\ttoo_close_to_price\t";
   if(OrderModify(ticket, OrderOpenPrice(), sl, OrderTakeProfit(), 0, clrNONE)) return "ok\t" + IntegerToString(ticket);
   return "error\t" + IntegerToString(GetLastError()) + "\tmodify";
}

void SortNames(string &names[])
{
   for(int i = 1; i < ArraySize(names); i++)
   {
      string key = names[i];
      int j = i - 1;
      while(j >= 0 && StringCompare(names[j], key) > 0)
      {
         names[j + 1] = names[j];
         j--;
      }
      names[j + 1] = key;
   }
}

bool ProcessCommands()
{
   string names[];
   string name;
   ResetLastError();
   long search = FileFindFirst(Folder + "\\commands\\*.txt", name, FILE_COMMON);
   DiagFind = search == INVALID_HANDLE ? "find_failed:" + IntegerToString(GetLastError()) : "found:" + name;
   DiagOpen = "";
   if(search == INVALID_HANDLE) return false;
   do
   {
      int n = ArraySize(names);
      ArrayResize(names, n + 1);
      names[n] = name;
   }
   while(FileFindNext(search, name));
   FileFindClose(search);
   SortNames(names);
   bool any = false;
   for(int i = 0; i < ArraySize(names) && i < 5; i++)
   {
      string path = Folder + "\\commands\\" + names[i];
      ResetLastError();
      int handle = FileOpen(path, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
      if(handle == INVALID_HANDLE)
      {
         DiagOpen = "open_failed:" + IntegerToString(GetLastError()) + ":" + names[i];
         continue;
      }
      string line = FileReadString(handle);
      FileClose(handle);
      string cells[];
      int count = StringSplit(line, '\t', cells);
      string answer;
      long issued = count > 0 ? StringToInteger(cells[count - 1]) : 0;
      if(count < 3) answer = "error\tbad_command\t";
      else if(issued <= 0 || (long)TimeGMT() - issued > InpMaxCommandAgeSeconds) answer = "error\tstale_command\t";
      else if(cells[0] == "place") answer = Place(cells);
      else if(cells[0] == "cancel") answer = Cancel(cells, false);
      else if(cells[0] == "close") answer = Cancel(cells, true);
      else if(cells[0] == "modify") answer = MoveStop(cells);
      else answer = "error\tbad_command\t";
      string receipt = Folder + "\\receipts\\" + StringSubstr(names[i], 0, StringLen(names[i]) - 4) + ".txt";
      if(WriteText(receipt, answer + "\n"))
         FileDelete(path, FILE_COMMON);
      Print("FxAiTrader: ", line, " -> ", answer);
      any = true;
   }
   return any;
}

// Safety net (v1.003): from InpWeekendMinutes before Saturday 05:00 JST (Friday 20:00 UTC) the EA deletes and closes
// every order of its magics by itself, in case the server (which does this 10 minutes before) is down.
bool WeekendSweep()
{
   MqlDateTime t;
   TimeToStruct(TimeGMT(), t);
   int minute = t.hour * 60 + t.min;
   if(t.day_of_week != 5 || minute < 20 * 60 - InpWeekendMinutes || minute >= 22 * 60) return false;
   bool any = false;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES) || !AllowedMagic(OrderMagicNumber())) continue;
      int ticket = OrderTicket(), type = OrderType();
      string comment = OrderComment();
      bool done;
      if(type > OP_SELL)
         done = OrderDelete(ticket);
      else
      {
         RefreshRates();
         double price = type == OP_BUY ? MarketInfo(OrderSymbol(), MODE_BID) : MarketInfo(OrderSymbol(), MODE_ASK);
         done = OrderClose(ticket, OrderLots(), price, InpSlippagePoints, clrNONE);
      }
      Print("FxAiTrader: weekend clean-up ", comment, " #", ticket, done ? " ok" : " failed " + IntegerToString(GetLastError()));
      any = true;
   }
   return any;
}

int OnInit()
{
   if(InpFolder != "") Folder = InpFolder;
   string parts[];
   int count = StringSplit(InpMagics == "" ? "2601,2602" : InpMagics, ',', parts);
   ArrayResize(Magics, count);
   for(int i = 0; i < count; i++)
      Magics[i] = (int)StringToInteger(parts[i]);
   count = StringSplit(InpSymbols == "" ? "GOLD#,USDJPY#,GBPUSD#" : InpSymbols, ',', Symbols);
   for(int i = 0; i < count; i++)
   {
      StringTrimLeft(Symbols[i]);
      StringTrimRight(Symbols[i]);
   }
   FolderCreate("FxAnalyzer", FILE_COMMON);
   FolderCreate(Folder, FILE_COMMON);
   FolderCreate(Folder + "\\commands", FILE_COMMON);
   FolderCreate(Folder + "\\receipts", FILE_COMMON);
   OffsetSeconds = FallbackOffset();
   EventSetTimer(MathMax(1, InpTimerSeconds));
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
}

void OnTick()
{
   LastTickMs = GetTickCount();
}

void OnTimer()
{
   UpdateOffset();
   bool acted = false;
   if(!IsDemoAccount())
   {
      DiagBranch = "not_demo";
      Problem("not a demo account: no orders are sent");
   }
   else if(!IsConnected() || !IsTradeAllowed())
   {
      DiagBranch = "waiting";
      Problem("not connected or AutoTrading is off: commands wait");
   }
   else
   {
      DiagBranch = "processing";
      Problem("");
      acted = ProcessCommands();
      if(WeekendSweep()) acted = true;
   }
   // A real account writes no report: an EA put on the wrong terminal must not hide the demo terminal's report.
   if(IsDemoAccount() && (acted || TimeLocal() - LastReport >= InpReportSeconds))
      WriteReport();
}
