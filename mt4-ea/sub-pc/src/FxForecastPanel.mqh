// Two-row AI direction panel: Claude's six-hour forecast on top, Codex's below (v1.303: one see-through picture).
// Sub PC copy of the main PC panel (FxAnalyzerDrawings v1.304), same look and rules. The only difference is
// the input: here each AI has its own file written by the server (forecast.tsv = Claude, forecast-codex.tsv
// = Codex, one line each); anything invalid, expired or missing shows that row as "-".
// The panel is one picture (a bitmap label with an alpha channel), so its cell backgrounds and borders can be
// see-through (InpForecastTransparency 0 = opaque ... 100 = no background). Arrows and text stay opaque.
const string FxForecastPrefix = "__FX_AI_FORECAST_";
const string FxForecastName = "__FX_AI_FORECAST_panel";
// MT4 names a resource after the program file, so every chart running this EA would share one "::name"
// picture: redrawing one chart (e.g. a timeframe switch) would repaint the panel on all of them. One per chart.
string FxForecastResource() { return "::FxForecastPanel_" + IntegerToString(ChartID()); }
const int FxForecastColumns = 3, FxForecastRows = 3;
string FxForecastShown = "";
uint FxForecastPixels[];

void FxClearForecast()
{
   ObjectsDeleteAll(0, FxForecastPrefix, 0, -1); // also the buttons of v1.302 and earlier
   ResourceFree(FxForecastResource());
   FxForecastShown = "";
}

uint FxArgb(color shade, int alpha)
{
   return ((uint)alpha << 24) | (((uint)shade & 0xFF) << 16) | ((uint)shade & 0xFF00) | (((uint)shade >> 16) & 0xFF);
}

// One cell: border, background and centred text, at column / row of the panel picture.
void FxPaintCell(int column, int row, string caption, color ink, int fontSize, string fontName, int alpha)
{
   int w = InpForecastCellWidth, h = InpForecastCellHeight, width = FxForecastColumns * w;
   uint background = FxArgb(C'21,23,41', alpha), border = FxArgb(C'117,117,127', alpha);
   for(int y = 0; y < h; y++)
      for(int x = 0; x < w; x++)
         FxForecastPixels[(row * h + y) * width + column * w + x] =
            (x == 0 || y == 0 || x == w - 1 || y == h - 1) ? border : background;
   uint textWidth = 0, textHeight = 0;
   TextSetFont(fontName, -fontSize * 10);
   TextGetSize(caption, textWidth, textHeight);
   TextOut(caption, column * w + (w - (int)textWidth) / 2, row * h + (h - (int)textHeight) / 2, TA_LEFT | TA_TOP,
           FxForecastPixels, width, FxForecastRows * h, FxArgb(ink, 255), COLOR_FORMAT_ARGB_NORMALIZE);
}

int FxForecastIndex(FxForecastTimeframe timeframe)
{
   switch(timeframe)
   {
      case ForecastD1: return 3;
      case ForecastH1: return 4;
      case ForecastH4: return 5;
      case ForecastW1: return 6;
   }
   return -1;
}

// Left column: the timeframe on screen (H1 and below show H1). Right column: InpForecastRight, fixed.
FxForecastTimeframe FxChartForecastFrame()
{
   int period = Period();
   if(period <= PERIOD_H1) return ForecastH1;
   if(period <= PERIOD_H4) return ForecastH4;
   if(period <= PERIOD_D1) return ForecastD1;
   return ForecastW1;
}

string FxForecastFrameName(FxForecastTimeframe timeframe)
{
   string frames[] = {"D1", "H1", "H4", "W1"};
   int index = FxForecastIndex(timeframe) - 3;
   return index >= 0 && index < ArraySize(frames) ? frames[index] : "";
}

void FxPaintArrow(int column, int row, string direction, int alpha)
{
   string arrow = ShortToString((ushort)(direction == "up" ? 0x25B2 : direction == "down" ? 0x25BC : 0x2192));
   color ink = direction == "up" ? C'222,25,60' : direction == "down" ? C'52,91,216' : C'0,180,155';
   if(direction == "")
   {
      arrow = "-";
      ink = clrSilver;
   }
   FxPaintCell(column, row, arrow, ink, InpForecastArrowSize, InpForecastArrowFont, alpha);
}

bool FxIsForecastDirection(string direction)
{
   return direction == "up" || direction == "down" || direction == "neutral";
}

// Allow a six-hour analysis slot, ten minutes of grace and five seconds for clock skew.
const long FxForecastMaxLeadSeconds = 6 * 3600 + 10 * 60 + 5;

bool FxForecastRow(string raw, string &row[], int &count)
{
   count = StringSplit(raw, '\t', row);
   bool valid = ((count == 5 && row[0] == "1") || (count == 7 && row[0] == "2")) && row[1] == Symbol();
   for(int i = 3; valid && i < count; i++)
      valid = FxIsForecastDirection(row[i]);
   if(valid)
   {
      long expiry = StringToInteger(row[2]);
      long now = (long)TimeGMT();
      valid = IntegerToString(expiry) == row[2] && expiry > now && expiry <= now + FxForecastMaxLeadSeconds;
   }
   return valid;
}

string FxForecastDirection(string &row[], int count, bool valid, FxForecastTimeframe timeframe)
{
   int index = FxForecastIndex(timeframe);
   return valid && index >= 0 && index < count ? row[index] : "";
}

string FxReadForecastLine(string path)
{
   string line = "";
   int file = FileOpen(path, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE, 0, CP_UTF8);
   if(file != INVALID_HANDLE)
   {
      if(FileSize(file) <= 1024) line = FileReadString(file);
      FileClose(file);
   }
   return line;
}

void FxUpdateForecast(string claudePath, string codexPath)
{
   string lines[2];
   lines[0] = FxReadForecastLine(claudePath);
   lines[1] = FxReadForecastLine(codexPath);
   string claude[], codex[];
   int claudeCount = 0, codexCount = 0;
   bool claudeValid = FxForecastRow(lines[0], claude, claudeCount);
   bool codexValid = FxForecastRow(lines[1], codex, codexCount);
   if(!claudeValid && !codexValid)
   {
      if(FxForecastShown != "")
      {
         FxClearForecast();
         ChartRedraw();
      }
      return;
   }

   // What is on screen; an expired row changes it, so the panel redraws that row as "-".
   FxForecastTimeframe left = FxChartForecastFrame();
   string shown = IntegerToString((int)left) + "\n" + (claudeValid ? lines[0] : "-") + "\n" + (codexValid ? lines[1] : "-");
   if(shown == FxForecastShown && ObjectFind(0, FxForecastName) >= 0) return;

   string leftFrame = FxForecastFrameName(left), rightFrame = FxForecastFrameName(InpForecastRight);
   int w = InpForecastCellWidth, h = InpForecastCellHeight;
   int width = FxForecastColumns * w, height = FxForecastRows * h;
   int alpha = (int)MathRound(255.0 * (100 - MathMax(0, MathMin(100, InpForecastTransparency))) / 100.0);
   bool ok = leftFrame != "" && rightFrame != "" && ArrayResize(FxForecastPixels, width * height) == width * height;
   if(ok)
   {
      ArrayInitialize(FxForecastPixels, 0);
      FxPaintCell(0, 0, "AI", clrWhite, InpForecastHeaderSize, InpForecastHeaderFont, alpha);
      FxPaintCell(1, 0, leftFrame, clrWhite, InpForecastHeaderSize, InpForecastHeaderFont, alpha);
      FxPaintCell(2, 0, rightFrame, clrWhite, InpForecastHeaderSize, InpForecastHeaderFont, alpha);
      FxPaintCell(0, 1, "Cl", C'230,140,100', InpForecastHeaderSize, InpForecastHeaderFont, alpha);
      FxPaintArrow(1, 1, FxForecastDirection(claude, claudeCount, claudeValid, left), alpha);
      FxPaintArrow(2, 1, FxForecastDirection(claude, claudeCount, claudeValid, InpForecastRight), alpha);
      FxPaintCell(0, 2, "Cx", C'120,200,170', InpForecastHeaderSize, InpForecastHeaderFont, alpha);
      FxPaintArrow(1, 2, FxForecastDirection(codex, codexCount, codexValid, left), alpha);
      FxPaintArrow(2, 2, FxForecastDirection(codex, codexCount, codexValid, InpForecastRight), alpha);
      ObjectsDeleteAll(0, FxForecastPrefix, 0, OBJ_BUTTON); // the cells of v1.302 and earlier
      ok = ResourceCreate(FxForecastResource(), FxForecastPixels, width, height, 0, 0, width, COLOR_FORMAT_ARGB_NORMALIZE)
         && (ObjectFind(0, FxForecastName) >= 0 || ObjectCreate(0, FxForecastName, OBJ_BITMAP_LABEL, 0, 0, 0))
         && ObjectSetInteger(0, FxForecastName, OBJPROP_CORNER, CORNER_RIGHT_UPPER)
         && ObjectSetInteger(0, FxForecastName, OBJPROP_XDISTANCE, 7 + width)
         && ObjectSetInteger(0, FxForecastName, OBJPROP_YDISTANCE, 22)
         && ObjectSetInteger(0, FxForecastName, OBJPROP_BACK, false)
         && ObjectSetInteger(0, FxForecastName, OBJPROP_SELECTABLE, false)
         && ObjectSetInteger(0, FxForecastName, OBJPROP_HIDDEN, true)
         && ObjectSetString(0, FxForecastName, OBJPROP_BMPFILE, 0, FxForecastResource())
         && ObjectSetString(0, FxForecastName, OBJPROP_BMPFILE, 1, FxForecastResource());
   }
   if(ok)
      FxForecastShown = shown;
   else
      FxClearForecast();
   ChartRedraw();
}
