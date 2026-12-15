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

