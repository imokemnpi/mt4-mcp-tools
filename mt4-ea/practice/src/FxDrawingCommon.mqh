bool SafeKey(const string value)
{
   int n = StringLen(value);
   if(n < 1 || n > 40) return false;
   for(int i = 0; i < n; i++)
   {
      ushort c = StringGetCharacter(value, i);
      if(!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '-' || c == '_')) return false;
   }
   return true;
}

string JsonString(const string value)
{
   string out = "\"";
   for(int i = 0; i < StringLen(value); i++)
   {
      ushort c = StringGetCharacter(value, i);
      if(c == 34) out += "\\\"";
      else if(c == 92) out += "\\\\";
      else if(c < 32 || (c >= 0xD800 && c <= 0xDFFF)) out += StringFormat("\\u%04X", (int)c);
      else out += ShortToString(c);
   }
   return out + "\"";
}

string IsoUtc(const datetime value)
{
   MqlDateTime dt;
   TimeToStruct(value, dt);
   return StringFormat("%04d-%02d-%02dT%02d:%02d:%02dZ", dt.year, dt.mon, dt.day, dt.hour, dt.min, dt.sec);
}

bool ParseOffset(const string value, int &minutes)
{
   int n = StringLen(value), start = 0;
   if(n == 0) return false;
   ushort first = StringGetCharacter(value, 0);
   if(first == '-' || first == '+') start = 1;
   if(start == n) return false;
   for(int i = start; i < n; i++)
      if(StringGetCharacter(value, i) < '0' || StringGetCharacter(value, i) > '9') return false;
   if(n > 5) return false;
   minutes = (int)StringToInteger(value);
   return minutes >= -840 && minutes <= 840;
}

bool LoadOffsetSchedule()
{
   ArrayResize(TransitionUtc, 0);
   ArrayResize(TransitionOffsets, 0);
   if(InpOffsetSchedule == "") return true;
   string entries[];
   int count = StringSplit(InpOffsetSchedule, ';', entries);
   if(count < 1 || count > 32) return false;
   ArrayResize(TransitionUtc, count);
   ArrayResize(TransitionOffsets, count);
   for(int i = 0; i < count; i++)
   {
      string pair[];
      if(StringSplit(entries[i], '=', pair) != 2) return false;
      datetime cutoff = StringToTime(pair[0]);
      if(cutoff <= 0 || TimeToString(cutoff, TIME_DATE | TIME_MINUTES) != pair[0]) return false;
      if(i > 0 && cutoff <= TransitionUtc[i - 1]) return false;
      int offset;
      if(!ParseOffset(pair[1], offset)) return false;
      TransitionUtc[i] = cutoff;
      TransitionOffsets[i] = offset;
   }
   return true;
}

// Try all configured UTC intervals. Reject ambiguous/nonexistent wall-clock times.
bool BrokerToUtc(const datetime brokerTime, datetime &utc)
{
   int matches = 0, count = ArraySize(TransitionUtc);
   for(int i = 0; i <= count; i++)
   {
      int offset = InpBrokerUtcOffsetMinutes;
      if(i > 0) offset = TransitionOffsets[i - 1];
      datetime candidate = (datetime)((long)brokerTime - (long)offset * 60);
      if(candidate <= 0) continue;
      if(i > 0 && candidate < TransitionUtc[i - 1]) continue;
      if(i < count && candidate >= TransitionUtc[i]) continue;
      utc = candidate;
      matches++;
   }
   return matches == 1;
}

datetime FxUtcToBroker(const long utc)
{
   if(utc == 0) return 0;
   int offset = InpBrokerUtcOffsetMinutes;
   for(int i = 0; i < ArraySize(TransitionUtc); i++)
   {
      if(utc < TransitionUtc[i]) break;
      offset = TransitionOffsets[i];
   }
   return (datetime)(utc + (long)offset * 60);
}
