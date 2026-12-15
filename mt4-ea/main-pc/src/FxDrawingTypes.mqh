const string FX_MIRROR_PREFIX = "__FXSYNC_";
const string FX_SAVED_LABEL = "__FX_DRAWING_SAVED";
string FxArrowNames[11] = {"arrow","up","down","buy","sell","thumb_up","thumb_down","stop","check","left_price","right_price"};
int FxArrowTypes[11] = {OBJ_ARROW,OBJ_ARROW_UP,OBJ_ARROW_DOWN,OBJ_ARROW_BUY,OBJ_ARROW_SELL,
   OBJ_ARROW_THUMB_UP,OBJ_ARROW_THUMB_DOWN,OBJ_ARROW_STOP,OBJ_ARROW_CHECK,OBJ_ARROW_LEFT_PRICE,OBJ_ARROW_RIGHT_PRICE};

string FxArrowName(const int type)
{
   for(int i = 0; i < 11; i++) if(FxArrowTypes[i] == type) return FxArrowNames[i];
   return "";
}

int FxDrawingType(const string name)
{
   if(name == "horizontal_line") return OBJ_HLINE;
   if(name == "trend_line") return OBJ_TREND;
   for(int i = 0; i < 11; i++) if(FxArrowNames[i] == name) return FxArrowTypes[i];
   return -1;
}
