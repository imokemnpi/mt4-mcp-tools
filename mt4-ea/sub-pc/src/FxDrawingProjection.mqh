const string FX_MIRROR_MARKER = "\n";
string FxAppliedRevision = "";

bool FxDecodeHex(const string value, string &decoded)
{
   decoded = "";
   if(StringLen(value) % 4 != 0) return false;
   for(int i = 0; i < StringLen(value); i += 4)
   {
      int code = 0;
      for(int j = 0; j < 4; j++)
      {
         ushort ch = StringGetCharacter(value, i + j);
         if(ch >= '0' && ch <= '9') code = 16 * code + ch - '0';
         else if(ch >= 'a' && ch <= 'f') code = 16 * code + ch - 'a' + 10;
         else return false;
      }
      if(code == 0) return false;
      decoded += ShortToString((ushort)code);
   }
   return true;
}

bool FxHexId(const string value, const int size)
{
   if(StringLen(value) != size) return false;
   for(int i = 0; i < size; i++)
   {
      ushort c = StringGetCharacter(value, i);
      if(!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
   }
   return true;
}

bool FxOwnsDrawing(const string name)
{
   // MT4 may drop display properties when reloading chart objects. The reserved
   // name includes the complete generated identifier and survives reloads.
   return StringFind(name, FX_MIRROR_PREFIX) == 0 &&
          FxHexId(StringSubstr(name, StringLen(FX_MIRROR_PREFIX)), 32);
}

struct FxDrawing
{
   string name, description;
   int kind, shade, width, style, code;
   datetime time1, time2;
   double price1, price2;
   bool ray;
};

bool FxReadInbox(const int handle, string &revision, FxDrawing &items[])
{
   string header[], symbol;
   if(StringSplit(FileReadString(handle), '\t', header) != 3 ||
      !FxHexId(header[0], 64) || !FxDecodeHex(header[1], symbol) || symbol != Symbol()) return false;
   revision = header[0];
   if(revision == FxAppliedRevision) return true;
   FileReadString(handle); // JSON metadata is consumed by the MCP server.
   int count = (int)StringToInteger(header[2]);
   if(count < 0 || count > 500 || IntegerToString(count) != header[2]) return false;
   if(ArrayResize(items, count) != count) return false;
   for(int i = 0; i < count; i++)
   {
      if(FileIsEnding(handle)) return false;
      string row[];
      if(StringSplit(FileReadString(handle), '\t', row) != 12 || !FxHexId(row[0], 32) ||
         StringSubstr(row[11], 0, 1) != "x" || !FxDecodeHex(StringSubstr(row[11], 1), items[i].description)) return false;
      items[i].name = FX_MIRROR_PREFIX + row[0];
      items[i].kind = FxDrawingType(row[1]);
      if(items[i].kind < 0) return false;
      if(ObjectFind(0, items[i].name) >= 0 &&
         (!FxOwnsDrawing(items[i].name) || ObjectGetInteger(0, items[i].name, OBJPROP_TYPE) < 0)) return false;
      for(int p = 0; p < i; p++) if(items[p].name == items[i].name) return false;
      items[i].time1 = FxUtcToBroker(StringToInteger(row[2]));
      items[i].time2 = FxUtcToBroker(StringToInteger(row[4]));
      items[i].price1 = StringToDouble(row[3]);
      items[i].price2 = StringToDouble(row[5]);
      items[i].ray = row[6] == "1";
      items[i].shade = (int)StringToInteger(row[7]);
      items[i].width = (int)StringToInteger(row[8]);
      items[i].style = (int)StringToInteger(row[9]);
      items[i].code = (int)StringToInteger(row[10]);
      if(!MathIsValidNumber(items[i].price1) || !MathIsValidNumber(items[i].price2) ||
         (items[i].kind != OBJ_HLINE && items[i].time1 <= 0) ||
         (items[i].kind == OBJ_TREND && items[i].time2 <= 0) ||
         items[i].shade < 0 || items[i].shade > 0xFFFFFF || items[i].width < 1 || items[i].width > 5 ||
         items[i].style < 0 || items[i].style > 4 || items[i].code < 0 || items[i].code > 255) return false;
   }
   return FileIsEnding(handle);
}

bool FxUpsertDrawing(const FxDrawing &item)
{
   string name = item.name;
   if(ObjectFind(0, name) >= 0 && ObjectGetInteger(0, name, OBJPROP_TYPE) != item.kind)
      if(!ObjectDelete(0, name)) return false;
   if(ObjectFind(0, name) < 0)
   {
      if(!ObjectCreate(0, name, (ENUM_OBJECT)item.kind, 0, item.time1, item.price1, item.time2, item.price2)) return false;
   }
   if(!ObjectMove(0, name, 0, item.time1, item.price1) ||
      !ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) ||
      !ObjectSetString(0, name, OBJPROP_TOOLTIP, FX_MIRROR_MARKER) ||
      !ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) ||
      !ObjectSetInteger(0, name, OBJPROP_COLOR, item.shade) ||
      !ObjectSetInteger(0, name, OBJPROP_WIDTH, item.width) ||
      !ObjectSetInteger(0, name, OBJPROP_STYLE, item.style) ||
      !ObjectSetString(0, name, OBJPROP_TEXT, item.description)) return false;
   if((item.kind == OBJ_HLINE || item.kind == OBJ_TREND) &&
      !ObjectSetInteger(0, name, OBJPROP_BACK, InpSyncedLinesInBackground)) return false;
   if(item.kind == OBJ_TREND && (!ObjectMove(0, name, 1, item.time2, item.price2) ||
      !ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, item.ray))) return false;
   if(item.kind == OBJ_ARROW && !ObjectSetInteger(0, name, OBJPROP_ARROWCODE, item.code)) return false;
   return true;
}

bool FxApplyInbox()
{
   string folder = BaseFolder + "\\drawings\\";
   string filename = folder + "latest.txt";
   int handle = FileOpen(filename, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ, 0, CP_UTF8);
   if(handle == INVALID_HANDLE) return !FileIsExist(filename, FILE_COMMON);
   FxDrawing items[];
   string revision;
   bool valid = FxReadInbox(handle, revision, items);
   FileClose(handle);
   if(!valid) return false;
   if(revision == FxAppliedRevision) return true;
   for(int i = 0; i < ArraySize(items); i++) if(!FxUpsertDrawing(items[i])) return false;
   for(int index = ObjectsTotal(0, 0, -1) - 1; index >= 0; index--)
   {
      string name = ObjectName(0, index, 0, -1);
      if(!FxOwnsDrawing(name)) continue;
      bool present = false;
      for(int i = 0; i < ArraySize(items); i++) if(items[i].name == name) { present = true; break; }
      if(!present && !ObjectDelete(0, name)) return false;
   }
   ChartRedraw();
   string temp = folder + "applied.part";
   handle = FileOpen(temp, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(handle == INVALID_HANDLE) return false;
   uint written = FileWriteString(handle, revision);
   FileClose(handle);
   if(written != 64 || !FileMove(temp, FILE_COMMON, folder + "applied.txt", FILE_COMMON | FILE_REWRITE)) return false;
   FxAppliedRevision = revision;
   return true;
}
