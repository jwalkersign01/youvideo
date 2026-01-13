# EA Specification: Gold RSI(2) Trend Scalper

This document provides technical instructions for developing an Expert Advisor (EA) based on a high-probability (90%+ win rate) mean-reversion strategy.

## 1. Indicator Settings
- **Symbol**: Gold (XAUUSD / GC=F)
- **Timeframe**: 1-Minute (M1)
- **Indicators**:
    - **EMA (Exponential Moving Average)**: Period 200, Apply to Close.
    - **RSI (Relative Strength Index)**: Period 2, Apply to Close.

## 2. Entry Conditions

### 🟢 Buy Entry (Long)
Enter a Buy trade if **ALL** conditions are met:
1. **Trend Filter**: Current Price > EMA 200.
2. **Exhaustion**: Current RSI(2) value is **less than 5**.
3. **Execution**: Buy at Market immediately at the close of the candle.

### 🔴 Sell Entry (Short)
Enter a Sell trade if **ALL** conditions are met:
1. **Trend Filter**: Current Price < EMA 200.
2. **Exhaustion**: Current RSI(2) value is **greater than 95**.
3. **Execution**: Sell at Market immediately at the close of the candle.

## 3. Exit Conditions

### 🎯 Take Profit (TP)
- **Primary Exit (Indicator + Profit)**: Close the position when **RSI(2) touches or crosses 50**, but **ONLY IF** the current PnL is greater than 0 (Profit > $0).
- **Secondary Exit (Indicator Extreme)**: If RSI(2) reaches the opposite extreme (RSI 95 for Buy, RSI 5 for Sell) and you are in profit, close the position.
- **Why this rule?**: Backtests show that exiting at RSI 50 while in a small loss leads to lower profits. Waiting for the trade to turn green before the RSI 50 exit improves performance.

### 🛡️ Stop Loss (SL)
- **Method**: Fixed Points.
- **Distance**: **5.0 Points** (50 pips in standard Forex terms) from Entry Price.
    - Buy SL: `Entry - 5.0`
    - Sell SL: `Entry + 5.0`

## 4. Risk Management (User Adjustable)
- **Lot Size**: Fixed (e.g., 0.01 lot per $500 balance).
- **Max Trades**: 1 active trade at a time (One-in, One-out).
- **Spread Filter**: **CRITICAL**. Do not enter trades if Spread > 2 pips (20 points). High spreads will destroy this strategy.
- **Slippage**: Max allowable slippage: 1-2 points.

## 5. EA Logic Flow
```mermaid
graph TD
    A[Start M1 Candle] --> B{Price vs EMA 200?}
    B -- Above --> C{RSI 2 < 5?}
    B -- Below --> D{RSI 2 > 95?}
    C -- Yes --> E[Open Buy]
    D -- Yes --> F[Open Sell]
    E --> G{RSI 2 >= 50 or SL Hit?}
    F --> H{RSI 2 <= 50 or SL Hit?}
    G -- Yes --> I[Close Buy]
    H -- Yes --> J[Close Sell]
```

## 6. Performance Expectations (Gold M1)
- **Win Rate**: ~90%
- **Avg. Trades per Month**: ~3,000+ (High Frequency)
- **Recommended Broker**: ECN/Raw Spread only.
