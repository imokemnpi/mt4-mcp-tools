// v1.306: the Sub PC's trades on this chart, for looking only. Nothing here sends an order.
// Open trade: entry, stop and target as lines from the entry bar to the current one, with the side, lots and
// result at the right end. Closed this week: one line from entry to exit, green for a gain, red for a loss.
// The local file holds the rows of GET /ea/trades. Every object starts with FxTradePrefix, and ReadDrawings
// skips that prefix, so the AI never takes these lines for hand-drawn ones.
const string FxTradePrefix = "__FX_TRADE_";
const int FxTradeMinBars = 10;         // a new trade's lines are at least this long
const long FxTradeStaleSeconds = 300;  // an older report is marked with "?"
string FxTradesShown = "";

void FxClearTrades()
{
   ObjectsDeleteAll(0, FxTradePrefix, 0, -1);
   FxTradesShown = "";
}

bool FxTradeKeep(const string &kept[], const int count, const string name)
{
   for(int i = 0; i < count; i++)
      if(kept[i] == name) return true;
   return false;
}

void FxTradeNote(string &kept[], int &count, const string name)
{
   ArrayResize(kept, count + 1, 64);
   kept[count++] = name;
}

bool FxTradeCommon(const string name, const color shade, const string tip)
{
   return ObjectSetInteger(0, name, OBJPROP_COLOR, shade) && ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) &&
          ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) && ObjectSetInteger(0, name, OBJPROP_BACK, false) &&
          ObjectSetString(0, name, OBJPROP_TOOLTIP, tip);
}

bool FxTradeLine(string &kept[], int &count, const string name, const datetime from, const double fromPrice,
                 const datetime to, const double toPrice, const color shade, const int style, const int width, const string tip)
{
   FxTradeNote(kept, count, name);
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_TREND, 0, from, fromPrice, to, toPrice)) return false;
   return ObjectMove(0, name, 0, from, fromPrice) && ObjectMove(0, name, 1, to, toPrice) &&
          ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false) && ObjectSetInteger(0, name, OBJPROP_STYLE, style) &&
          ObjectSetInteger(0, name, OBJPROP_WIDTH, width) && FxTradeCommon(name, shade, tip);
}

// "+1,300" / "-4,533"; the yen sign word only for a yen account, the currency code otherwise.
string FxTradeMoney(const double value, const string currency)
{
   bool yen = currency == "JPY";
   string digits = DoubleToString(MathAbs(value), yen ? 0 : 2);
   int point = StringFind(digits, ".");
   for(int i = (point < 0 ? StringLen(digits) : point) - 3; i > 0; i -= 3)
      digits = StringSubstr(digits, 0, i) + "," + StringSubstr(digits, i);
   return (value < 0 ? "-" : "+") + digits + (yen ? ShortToString(0x5186) : " " + currency);
}

bool FxTradeRows(const string text, string &lines[], int &count, long &reported, string &currency)
{
   string head[];
   count = StringSplit(text, '\n', lines);
   if(count < 1 || StringSplit(lines[0], '\t', head) != 5 || head[0] != "trades" || head[1] != "1" || head[2] != Symbol()) return false;
   reported = StringToInteger(head[3]);
   currency = head[4];
   return reported > 0;
}

bool FxDrawTrade(const string &cell[], string &kept[], int &count, const string currency, const bool stale)
{
   bool live = cell[1] == "live", buy = cell[2] == "buy";
   double open = StringToDouble(cell[4]), sl = StringToDouble(cell[5]), tp = StringToDouble(cell[6]);
   double exitPrice = StringToDouble(cell[9]), result = StringToDouble(cell[10]);
   long openUtc = StringToInteger(cell[7]), closeUtc = StringToInteger(cell[8]);
   if(openUtc <= 0 || open <= 0 || (!live && (closeUtc < openUtc || exitPrice <= 0))) return true; // a broken row: skip it
   if(!live && !InpShowClosedTrades) return true;
   datetime from = FxUtcToBroker(openUtc);
   string base = FxTradePrefix + cell[0];
   string side = buy ? ShortToString(0x8CB7) + ShortToString(0x3044) : ShortToString(0x58F2) + ShortToString(0x308A);
   string caption = side + " " + cell[3] + "  " + FxTradeMoney(result, currency);
   string tip = cell[11] + "  " + caption + "\n" + cell[4] + (live ? "  SL " + cell[5] + "  TP " + cell[6] : " > " + cell[9]);
   if(!live)
   {
      datetime to = FxUtcToBroker(closeUtc);
      color shade = result > 0 ? InpTradeWinColor : result < 0 ? InpTradeLossColor : clrSilver;
      return FxTradeLine(kept, count, base + "_result", from, open, to, exitPrice, shade, STYLE_SOLID, 2, tip);
   }
   int bars = MathMax(0, iBarShift(NULL, 0, from));
   datetime end = Time[0];
   if(bars < FxTradeMinBars) end = (datetime)(Time[0] + (FxTradeMinBars - bars) * PeriodSeconds());
   bool ok = FxTradeLine(kept, count, base + "_entry", from, open, end, open, InpTradeEntryColor, STYLE_SOLID, 2, tip);
   if(sl > 0) ok = FxTradeLine(kept, count, base + "_sl", from, sl, end, sl, InpTradeLossColor, STYLE_DOT, 1, "SL " + cell[5]) && ok;
   if(tp > 0) ok = FxTradeLine(kept, count, base + "_tp", from, tp, end, tp, InpTradeWinColor, STYLE_DOT, 1, "TP " + cell[6]) && ok;
   // With the chart shifted there is room right of the line. Without it the current bar is at the right edge, so
   // the caption sits above the line, ending at the current bar, and never runs off the chart.
   bool room = ChartGetInteger(0, CHART_SHIFT);
   datetime at = room ? end : Time[0];
   string name = base + "_text";
   FxTradeNote(kept, count, name);
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_TEXT, 0, at, open)) return false;
   return ObjectMove(0, name, 0, at, open) && ObjectSetString(0, name, OBJPROP_TEXT, " " + caption + (stale ? " ?" : "") + " ") &&
          ObjectSetString(0, name, OBJPROP_FONT, "Meiryo") && ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8) &&
          ObjectSetInteger(0, name, OBJPROP_ANCHOR, room ? ANCHOR_LEFT : ANCHOR_RIGHT_LOWER) &&
          FxTradeCommon(name, InpTradeEntryColor, tip) && ok;
}

void FxUpdateTrades(const string path)
{
   string text = "", lines[], currency = "";
   int total = 0;
   long reported = 0;
   if(InpShowTrades) ReadCommonText(path, text);
   StringReplace(text, "\r", "");
   if(!FxTradeRows(text, lines, total, reported, currency))
   {
      // Nothing to show (switched off, no file yet, or the chart now shows another symbol).
      if(FxTradesShown != "none")
      {
         FxClearTrades();
         FxTradesShown = "none";
         ChartRedraw();
      }
      return;
   }
   if(Bars < 1) return;
   bool stale = (long)TimeGMT() - reported > FxTradeStaleSeconds;
   int head = StringFind(text, "\n");
   string rows = head < 0 ? "" : StringSubstr(text, head);
   // The report time changes with every fetch; redraw only when something visible does. The timeframe and the
   // chart shift are part of it: after a timeframe switch the same bar time can mean other line ends.
   string shown = IntegerToString(Period()) + "/" + IntegerToString((long)Time[0]) + "/" +
                  IntegerToString(ChartGetInteger(0, CHART_SHIFT)) + (stale ? "?" : "") + rows;
   if(shown == FxTradesShown) return;
   string kept[];
   int count = 0;
   bool ok = true;
   for(int i = 1; i < total; i++)
   {
      string cell[];
      if(StringSplit(lines[i], '\t', cell) == 12) ok = FxDrawTrade(cell, kept, count, currency, stale) && ok;
   }
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
   {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, FxTradePrefix) == 0 && !FxTradeKeep(kept, count, name)) ObjectDelete(0, name);
   }
   FxTradesShown = ok ? shown : "";
   ChartRedraw();
}
