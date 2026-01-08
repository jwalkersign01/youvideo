//+------------------------------------------------------------------+
//|                                        Phoenix Grid Recovery.mq5 |
//|                                  Copyright 2026, Koushik Debnath |
//|                             Email: koushikdebnath929@gmail.com   |
//+------------------------------------------------------------------+
#property copyright "Koushik Debnath"
#property link      "koushikdebnath929@gmail.com"
#property version   "3.00"
#property strict

// Define available inputs
input string   AuthorizedName      = "Koushik Debnath"; // Owner Name
input string   AuthorizedEmail     = "koushikdebnath929@gmail.com"; // Owner Email
input group    "Strategy Settings"
input string   SymbolsList         = "EURUSD,GBPUSD,USDJPY,AUDUSD,NZDUSD,USDCAD,USDCHF,EURJPY,GBPJPY,EURGBP,EURCHF"; // Comma separated pairs
input double   InitialLot          = 0.01;         // Start Lot Size
input bool     UseATR_Grid         = true;         // Use ATR for Grid/TP?
input int      FixedGridPoints     = 100;          // Fixed Hedge Dist (if ATR false)
input int      FixedTPPoints       = 120;          // Fixed TP (if ATR false)
input double   ATR_Grid_Mult       = 0.8;          // ATR Multiplier for Hedge Dist
input double   ATR_TP_Mult         = 1.0;          // ATR Multiplier for TP
input int      ATR_Period          = 14;           // ATR Period
input double   RecoveryPercent     = 40.0;         // % of Profit to close losers
input double   EquityGuardPercent  = 50.0;         // Emergency Close at % Equity
input int      RSI_Period          = 14;           // RSI Period
input int      RSI_OB              = 70;           // RSI Overbought Level
input int      RSI_OS              = 30;           // RSI Oversold Level
input ulong    MagicNumber         = 929929;       // Magic Number
input group    "Dashboard Settings"
input bool     ShowDashboard       = true;         // Show Dashboard
input color    DashColor           = clrBlack;     // Background Color
input color    TextColor           = clrLime;      // Text Color

// Libraries
#include <Trade\Trade.mqh>
#include <Trade\SymbolInfo.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\AccountInfo.mqh>
#include <Trade\DealInfo.mqh>
#include <Trade\HistoryOrderInfo.mqh>

// Global Objects
CTrade         trade;
CSymbolInfo    symInfo;
CPositionInfo  posInfo;
CAccountInfo   accInfo;
CDealInfo      dealInfo;

// Arrays vs Structs
struct SymbolData {
   string name;
   int rsiHandle;
   int atrHandle; // ATR Handle
   double currentRSI;
   double currentATR; // Current ATR Value
   double dailyProfit;
   int wins;
   int losses;
   int activeTrades;
   double netPL;
};

SymbolData     g_Data[];
string         g_Symbols[];
double         g_GlobalRecoveryBucket = 0.0;
bool           g_IsCollapsed = false;

// Statistics
double         g_TotalProfitToday = 0.0;
int            g_TotalWins = 0;
int            g_TotalLosses = 0;

// Dashboard Layout
#define DASH_X 10
#define DASH_Y 50

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(20); // Allow 2 pips slippage to ensure fill
   trade.SetTypeFilling(ORDER_FILLING_IOC); // Use IOC or FOK depending on broker
   
   ushort u_sep = StringGetCharacter(",", 0);
   StringSplit(SymbolsList, u_sep, g_Symbols);
   
   int total = ArraySize(g_Symbols);
   ArrayResize(g_Data, total);
   
   Print("Phoenix Grid Recovery v3.0 Initializing...");
   
   for(int i=0; i<total; i++)
     {
      g_Data[i].name = g_Symbols[i];
      g_Data[i].activeTrades = 0;
      g_Data[i].netPL = 0;
      g_Data[i].wins = 0;
      g_Data[i].losses = 0;
      g_Data[i].dailyProfit = 0;
      
      if(!SymbolSelect(g_Data[i].name, true)) Print("Error selecting ", g_Data[i].name);
      
      g_Data[i].rsiHandle = iRSI(g_Data[i].name, PERIOD_M5, RSI_Period, PRICE_CLOSE);
      if(g_Data[i].rsiHandle == INVALID_HANDLE) Print("Error creating RSI for ", g_Data[i].name);
      
      // Initialize ATR
      g_Data[i].atrHandle = iATR(g_Data[i].name, PERIOD_M5, ATR_Period);
      if(g_Data[i].atrHandle == INVALID_HANDLE) Print("Error creating ATR for ", g_Data[i].name);
     }
   
   // Load History Stats for Today
   CalculateDailyStats();
   
   if(ShowDashboard) CreateDashboard();
   
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, "PGR_");
   for(int i=0; i<ArraySize(g_Data); i++) {
      IndicatorRelease(g_Data[i].rsiHandle);
      IndicatorRelease(g_Data[i].atrHandle);
   }
  }

//+------------------------------------------------------------------+
//| Main Tick Loop                                                   |
//+------------------------------------------------------------------+
void OnTick()
  {
   // 0. EMERGENCY EQUITY GUARD Check
   if(EquityGuardPercent > 0)
     {
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      if(balance > 0)
        {
         double pct = (equity / balance) * 100.0;
         if(pct < EquityGuardPercent)
           {
            Print("EMERGENCY: Equity dropped below ", EquityGuardPercent, "%! CLOSING ALL TRADES.");
            CloseAllTrades();
            return; // Stop processing
           }
        }
     }
  
   // 1. Update Portfolio Stats
   UpdateLiveStats();
   
   // 2. Loop Symbols
   for(int i=0; i<ArraySize(g_Data); i++)
     {
      // Copy RSI
      double rsi[]; ArraySetAsSeries(rsi, true);
      if(CopyBuffer(g_Data[i].rsiHandle, 0, 0, 2, rsi) > 0) g_Data[i].currentRSI = rsi[0];
      
      // Copy ATR
      double atr[]; ArraySetAsSeries(atr, true);
      if(CopyBuffer(g_Data[i].atrHandle, 0, 0, 1, atr) > 0) g_Data[i].currentATR = atr[0];
         
      ManageStrategy(i);
     }
     
   // 3. Global Recovery
   if(g_GlobalRecoveryBucket > 1.0) ProcessRecovery();
   
   // 4. Update Dashboard
   if(ShowDashboard) UpdateDashboard();
  }

//+------------------------------------------------------------------+
//| Close All (Panic Button)                                         |
//+------------------------------------------------------------------+
void CloseAllTrades()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      if(posInfo.SelectByIndex(i) && posInfo.Magic() == MagicNumber)
         trade.PositionClose(posInfo.Ticket());
     }
   // Remove Pending
   for(int i=OrdersTotal()-1; i>=0; i--)
     {
      if(OrderGetTicket(i) && OrderGetInteger(ORDER_MAGIC)==MagicNumber)
         trade.OrderDelete(OrderGetTicket(i));
     }
  }

//+------------------------------------------------------------------+
//| Strategy Logic                                                   |
//+------------------------------------------------------------------+
void ManageStrategy(int idx)
  {
   string symbol = g_Data[idx].name;
   double rsi = g_Data[idx].currentRSI;
   
   // DYNAMIC GRID CALCULATION
   double gridDist = 0;
   double tpDist = 0;
   
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   
   if(UseATR_Grid)
     {
      double atrVal = g_Data[idx].currentATR;
      // Safety: If ATR is 0 (error), fallback to fixed
      if(atrVal == 0) atrVal = FixedGridPoints * point;
      
      gridDist = atrVal * ATR_Grid_Mult;
      tpDist = atrVal * ATR_TP_Mult;
     }
   else
     {
      gridDist = FixedGridPoints * point;
      tpDist = FixedTPPoints * point;
     }
   
   // Round to nearest Point
   // We use raw price addition, which is fine, but visually cleaner to Normalize.
   
   // Count Positions
   int buys = 0; 
   int sells = 0;
   
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      if(posInfo.SelectByIndex(i) && posInfo.Symbol() == symbol && posInfo.Magic() == MagicNumber)
        {
         if(posInfo.PositionType() == POSITION_TYPE_BUY) buys++;
         if(posInfo.PositionType() == POSITION_TYPE_SELL) sells++;
        }
     }
     
   // Entry Logic (Only if Flat)
   if(buys == 0 && sells == 0)
     {
      int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      
      // BUY SIGNAL
      if(rsi < RSI_OS)
        {
         double price = SymbolInfoDouble(symbol, SYMBOL_ASK);
         double sl = 0; 
         double tp = NormalizeDouble(price + tpDist, digits);
         
         if(trade.Buy(InitialLot, symbol, price, sl, tp, "RSI Buy"))
           {
            // Place Hedge Sell Stop
            double hedgePrice = NormalizeDouble(SymbolInfoDouble(symbol, SYMBOL_BID) - gridDist, digits);
            double hedgeTP = NormalizeDouble(hedgePrice - tpDist, digits);
            trade.SellStop(InitialLot, hedgePrice, symbol, 0, hedgeTP, 0, 0, "Hedge Sell Stop");
           }
        }
      // SELL SIGNAL
      else if(rsi > RSI_OB)
        {
         double price = SymbolInfoDouble(symbol, SYMBOL_BID);
         double sl = 0; 
         double tp = NormalizeDouble(price - tpDist, digits);
         
         if(trade.Sell(InitialLot, symbol, price, sl, tp, "RSI Sell"))
           {
            // Place Hedge Buy Stop
            double hedgePrice = NormalizeDouble(SymbolInfoDouble(symbol, SYMBOL_ASK) + gridDist, digits);
            double hedgeTP = NormalizeDouble(hedgePrice + tpDist, digits);
            trade.BuyStop(InitialLot, hedgePrice, symbol, 0, hedgeTP, 0, 0, "Hedge Buy Stop");
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Recovery Engine                                                  |
//+------------------------------------------------------------------+
void ProcessRecovery()
  {
   // Find Worst Trade across ALL symbols
   double worstProfit = 0;
   long worstTicket = 0;
   
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      if(posInfo.SelectByIndex(i) && posInfo.Magic() == MagicNumber)
        {
         if(posInfo.Profit() < worstProfit)
           {
            worstProfit = posInfo.Profit();
            worstTicket = posInfo.Ticket();
           }
        }
     }
     
   if(worstTicket > 0 && g_GlobalRecoveryBucket > 0)
     {
      double lossPerLot = 0;
      if(posInfo.SelectByTicket(worstTicket))
        {
         // Estimate loss per 0.01
         // Simple math: We have $Bucket. We want to close partial.
         // Let's close 0.01 if bucket > abs(proportional loss of 0.01)
         
         double totalVol = posInfo.Volume();
         double lossOf001 = (worstProfit / totalVol) * 0.01;
         
         // Secure check: ensure we cover the loss
         if(g_GlobalRecoveryBucket > MathAbs(lossOf001))
           {
            if(trade.PositionClosePartial(worstTicket, 0.01))
              {
               g_GlobalRecoveryBucket -= MathAbs(lossOf001);
               Print("RECOVERY: Closed 0.01 of #", worstTicket, " | Cost: $", DoubleToString(MathAbs(lossOf001), 2));
              }
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Trade History / Stats                                            |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction& trans, const MqlTradeRequest& request, const MqlTradeResult& result)
  {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
     {
      if(HistoryDealSelect(trans.deal))
        {
         long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT)
           {
            double profit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT);
            double swap = HistoryDealGetDouble(trans.deal, DEAL_SWAP); // Include costs
            double comm = HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
            double net = profit + swap + comm;
            
            // Stats Update
            string sym = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
            UpdateSymbolStats(sym, net);
            
            // Logic: Profit Sharing
            if(net > 0)
              {
               double share = net * (RecoveryPercent / 100.0);
               g_GlobalRecoveryBucket += share;
               Print("PROFIT: Shared $", DoubleToString(share, 2), " from ", sym);
              }
           }
        }
     }
  }

void CalculateDailyStats()
  {
   // Scan history for today
   HistorySelect(iTime(NULL, PERIOD_D1, 0), TimeCurrent());
   int deals = HistoryDealsTotal();
   
   for(int i=0; i<deals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(dealInfo.Select(ticket) && dealInfo.Magic() == MagicNumber && dealInfo.Entry() == DEAL_ENTRY_OUT)
        {
         double pl = dealInfo.Profit() + dealInfo.Swap() + dealInfo.Commission();
         UpdateSymbolStats(dealInfo.Symbol(), pl);
        }
     }
  }

void UpdateSymbolStats(string sym, double profit)
  {
   g_TotalProfitToday += profit;
   if(profit > 0) g_TotalWins++; else g_TotalLosses++;
   
   for(int i=0; i<ArraySize(g_Data); i++)
     {
      if(g_Data[i].name == sym)
        {
         g_Data[i].dailyProfit += profit;
         if(profit > 0) g_Data[i].wins++; else g_Data[i].losses++;
         break;
        }
     }
  }

void UpdateLiveStats()
  {
   // Loop positions for floating PL
   for(int i=0; i<ArraySize(g_Data); i++)
     {
      g_Data[i].netPL = 0;
      g_Data[i].activeTrades = 0;
     }
     
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      if(posInfo.SelectByIndex(i) && posInfo.Magic() == MagicNumber)
        {
         string s = posInfo.Symbol();
         for(int k=0; k<ArraySize(g_Data); k++)
           {
            if(g_Data[k].name == s)
              {
               g_Data[k].netPL += posInfo.Profit();
               g_Data[k].activeTrades++; 
               break;
              }
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Advanced GUI Dashboard                                           |
//+------------------------------------------------------------------+
void CreateDashboard()
  {
   string prefix = "PGR_";
   GUI_Rect(prefix+"BG", DASH_X, DASH_Y, 500, 400, DashColor);
   GUI_Label(prefix+"Title", DASH_X+10, DASH_Y+10, "PHOENIX RECOVERY GRID - " + AuthorizedName, clrGold, 10, true);
   GUI_Button(prefix+"BtnCol", DASH_X+470, DASH_Y+5, 20, 20, "-", clrGray);
  }

void UpdateDashboard()
  {
   string prefix = "PGR_";
   int y = DASH_Y + 40;
   int x = DASH_X + 10;
   
   if(g_IsCollapsed) return;
   
   // Global Stats Row
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double dd = bal - equity;
   double winRate = (g_TotalWins + g_TotalLosses) > 0 ? ((double)g_TotalWins / (g_TotalWins+g_TotalLosses)) * 100 : 0;
   
   GUI_Label(prefix+"Stat1", x, y, "Balance: $"+DoubleToString(bal,2) + "  Equity: $"+DoubleToString(equity,2), TextColor);
   y+=20;
   GUI_Label(prefix+"Stat2", x, y, "Drawdown: $"+DoubleToString(dd,2) + "  Recovery Pool: $"+DoubleToString(g_GlobalRecoveryBucket,2), clrOrange);
   y+=20;
   GUI_Label(prefix+"Stat3", x, y, "Total Profit Today: $"+DoubleToString(g_TotalProfitToday,2) + "  WinRate: "+DoubleToString(winRate,1)+"%", TextColor);
   y+=30;
   
   // Headers
   GUI_Label(prefix+"H1", x, y, "PAIR", clrWhite);
   GUI_Label(prefix+"H2", x+70, y, "TRADES", clrWhite);
   GUI_Label(prefix+"H3", x+130, y, "NET P/L", clrWhite);
   GUI_Label(prefix+"H4", x+210, y, "DAY P/L", clrWhite);
   GUI_Label(prefix+"H5", x+290, y, "RSI", clrWhite);
   GUI_Label(prefix+"H6", x+350, y, "W/L", clrWhite);
   y += 20;
   
   for(int i=0; i<ArraySize(g_Data); i++)
     {
      GUI_Label(prefix+"R_"+(string)i+"_1", x, y, g_Data[i].name, clrWhite);
      GUI_Label(prefix+"R_"+(string)i+"_2", x+70, y, (string)g_Data[i].activeTrades, clrGray);
      
      color plC = g_Data[i].netPL >= 0 ? clrLime : clrRed;
      GUI_Label(prefix+"R_"+(string)i+"_3", x+130, y, DoubleToString(g_Data[i].netPL, 2), plC);
      
      color dC = g_Data[i].dailyProfit >= 0 ? clrLime : clrRed;
      GUI_Label(prefix+"R_"+(string)i+"_4", x+210, y, DoubleToString(g_Data[i].dailyProfit, 2), dC);
      
      GUI_Label(prefix+"R_"+(string)i+"_5", x+290, y, DoubleToString(g_Data[i].currentRSI, 1), clrWhite);
      GUI_Label(prefix+"R_"+(string)i+"_6", x+350, y, (string)g_Data[i].wins + "/" + (string)g_Data[i].losses, clrGray);
      
      y += 18;
     }
  }

// GUI Helpers
void GUI_Rect(string name, int x, int y, int w, int h, color bg) {
   if(ObjectFind(0,name)<0) {
      ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
      ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
      ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   }
}

void GUI_Label(string name, int x, int y, string text, color c, int size=9, bool bold=false) {
   if(ObjectFind(0,name)<0) {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   }
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
}

void GUI_Button(string name, int x, int y, int w, int h, string text, color bg) {
   if(ObjectFind(0,name)<0) {
      ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   }
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam) {
   if(id == CHARTEVENT_OBJECT_CLICK && sparam == "PGR_BtnCol") {
      g_IsCollapsed = !g_IsCollapsed;
      if(g_IsCollapsed) {
         ObjectsDeleteAll(0, "PGR_R_");
         ObjectsDeleteAll(0, "PGR_Stat");
         ObjectsDeleteAll(0, "PGR_H");
      }
   }
}
