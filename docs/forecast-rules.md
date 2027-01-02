# Forecast rules

The forecast projects every account forward paycheck by paycheck under one ordered list of steps, taken from published general personal-finance guidance. It is a rules-based projection, not individual financial advice, and it never names a security or fund.

Each step has a threshold. Every threshold is a setting (`coinbox forecast settings`, Plan settings in the apps) whose default is the source's value, so every assumption can be seen and changed. The apps show that value and its range beside each setting as a suggestion, with one tap to take it. These are published rules of thumb and legal limits, not advice about anyone.

## The steps, in order

Spare money from each paycheck goes to the first step that isn't complete, then spills to the next.

| # | Step | Complete when | Default | Setting |
|---|---|---|---|---|
| 0 | Budget and essentials | Income is entered and there is a monthly cost | Living costs from spending history, or from targets (below) | `spendingBasis` |
| 1 | Starter emergency fund | Spare cash reaches the larger of the floor and N months of costs | $1,000 or 1 month, whichever is more [1][2][3] | `starterFundFloor`, `starterFundMonths` |
| 2 | Employer match | Each retirement deduction is at least the contribution that earns the whole match | Status only: the match comes out of pay before it lands, so the forecast says what to change, it moves no cash [1][2][4] | the deduction's `fullMatchAmount` |
| 3 | High-interest debt | Every card at or above the cutoff APR is paid off | 10% APR, highest rate first (avalanche) [1] | `highInterestAPRBasisPoints` |
| 4 | Full emergency fund | Spare cash reaches N months of costs, or a set amount | 3 months (sources give 3 to 6) [1][4] | `emergencyFundMonths`, `emergencyFundAmount` |
| 5 | IRA | This calendar year's IRA contributions reach the limit | $7,500 (2026 and 2027) [1][5] | `iraAnnualLimit` |
| 6 | HSA | This calendar year's HSA contributions (payroll and employer included) reach the limit | $4,500 self-only (2027); skipped unless an HSA account is chosen, because only a high-deductible plan qualifies [1][6] | `hsaAnnualLimit`, `hsaAccountID` |
| 7 | Employer plan to the limit | This calendar year's payroll contributions reach the elective deferral limit | $25,500 (2027). Status only, like step 2 [1][5] | `retirementPlanAnnualLimit` |
| 8+ | Your own goals | The goal's amount is set aside (cash) or in its account | None; listed order, after step 7. A date is compared with the finish date and moves nothing | `goals` |
| last | Everything else | never: it is where the rest goes | Money stays as cash [1] | none |

Beside the steps, the forecast reports the retirement savings rate (payroll retirement contributions, employee and employer, as a share of gross pay) against a target of 15% [7][10], and says what each paycheck would need to reach it. It moves no money.

A goal that is finished today only because money could move today (paying a card, an IRA, HSA or account goal) is not shown as done: it says the cash is there now.

Cards below the high-interest cutoff are low-interest debt: the forecast pays their minimums and nothing more. Mortgages and loans (tracking accounts) are shown unchanged.

## Where the sources agree and differ

- **Starter fund.** The r/personalfinance flowchart's step is a small starter fund before the match and debt [1]. The earlier summary of the flowchart gives "$1,000 or one month of expenses" [2]; the Bogleheads order starts with "at least the next month's bills" [3]; the Money Guy order says enough to cover the highest insurance deductible [4]; the CFPB gives no number [8]. The default takes the larger of $1,000 and one month.
- **High-interest cutoff.** The flowchart write-up [1] puts it at "anything above ~10%"; the r/financialindependence flowchart [9] uses above 15%. The default keeps 10%, the lower of the two. Bogleheads [3] and the Money Guy [4] give examples (cards at 20% and more) but no number.
- **Full emergency fund.** 3 to 6 months of expenses [1][4]; [9] gives 3 months with stable job prospects and 6 to 12 without. The default is the low end; raise `emergencyFundMonths` for less stable income.
- **IRA and HSA order.** The flowchart write-up puts the IRA before the HSA [1]; the Bogleheads order [3] and the r/financialindependence flowchart [9] put the HSA first. The forecast follows [1]; the order only matters when an HSA account is chosen.
- **Moderate-interest debt.** Bogleheads places debt above roughly the 10-year Treasury yield plus 3% after the tax-advantaged accounts [3]; [9] pays debt above the prime rate after the full emergency fund; the flowchart write-up has no separate tier [1]. The forecast has none.
- **Savings rate.** Fidelity suggests at least 15% of pre-tax income, employer match included [10]; the same figure is commonly quoted from r/personalfinance [7]. The Money Guy uses 25% [4].

## Living costs: spending or targets

Two figures are worked out and both are shown. `spendingBasis` picks one: `automatic` (the default) takes the spending history once there is enough of it, else the targets.

**From targets:** the monthly need of every target (Cost to Be Me), not counting card interest and card payment categories or hidden ones.

**From spending history** (this method is Coinbox's own choice, not from a source):

- The last 12 full calendar months; the current month isn't over, so it doesn't count. At least 3 months are needed.
- Money out of on-budget accounts in ordinary categories, refunds taken off. Card purchases count when bought; card payments, transfers between your accounts, money moved into an investment (asset) account, card interest and starting balances don't. Payments with no category aren't counted, and the screen says how many there are.
- A month with no transactions at all is left out, not counted as free. A first month whose data starts after the 7th is left out too.
- Irregular and yearly bills stay in and are averaged over the months.
- A one-off is left out: a single purchase above the larger of $500 and a quarter of the median month, in a category with no target, with no other charge from the same payee within 25% of it. Each one is listed.

## Pace, finish dates and a year from now

- **Progress** is what is there today: spare cash for the cash steps and cash goals, transfers into the IRA or HSA account since 1 January, an account goal's balance.
- **Pace** is what the projection puts into a step, divided by the calendar months from its first payment to its last.
- **A year from now** lists the steps that finish within 12 months of today, the step you would be on, and cash, card debt and retirement and savings accounts today and then.

## How the projection works

1. **Events.** From today to the horizon (12 months by default; any number of months can be asked for): today, each payday after today of every income, and the first of each month.
2. **Living costs** are spent day by day between events (monthly cost × 12 ÷ 365 a day).
3. **First of the month.** Each card with an APR is charged a month's interest (balance × APR ÷ 12, rounded to the tenth of a cent), then its minimum payment comes out of cash. On 1 January the year's IRA and HSA totals start again from zero.
4. **Payday.** Net pay lands in cash. Pre-tax deductions, and what the employer adds, land in the deduction's account (or a placeholder when no account is chosen).
5. **Holding back.** Cash keeps what living costs need until the next payday, the card minimums due before then, and any `reservedCash`. The rest is spare.
6. **Spare money** goes down the steps above at every event, today included, so cash already above what is needed goes down the steps on day one. Cash steps (1, 4) are levels: spare cash kept up to that level. Steps 3, 5, 6 and goals with an account move money out of cash. A goal kept as cash is set aside, so later IRA contributions don't take it back; only the emergency fund can. Steps 2 and 7 change nothing in the projection; the forecast says what to change at payroll.
7. **Cash accounts.** All on-budget checking, savings and cash count as one pool. For each account's line, the emergency fund (with cash set aside for goals and anything free) is shown in the emergency account (the first savings account unless another is chosen) and the rest in the account pay is deposited into. Any other cash account keeps today's balance.
8. **Estimates.** An income or a card's terms can be marked as an estimate (pay from an offer letter before the first pay stub, a stand-in card rate). The forecast then lists each estimate, marks the paychecks it touches, and says that its dates rest on them. Saving the real numbers without the mark clears it; in the app's income editor, changing either amount clears it.
9. **Not modelled.** Investment growth (contributions only, 0% return), taxes, raises, new card spending (assumed paid in full by the card's payment category each month), contributions made earlier in the calendar year that don't show as transfers into the IRA or HSA account, IRA income limits, and money spent from a finished goal.

## Actual against the plan

"Set as my plan" saves the projection as it stands. From then on each account shows the plan line next to its actual balance at each plan date up to today, and the difference.

## Sources

Read 2026-12-05 unless marked.

1. r/personalfinance "How to handle $" flowchart, as summarised in [finbarrow's analysis of the r/personalfinance flowchart](https://finbarrow.com/actualidad/rpersonalfinance-flowchart-analysis/). The wiki itself ([reddit.com/r/personalfinance/wiki/commontopics](https://www.reddit.com/r/personalfinance/wiki/commontopics)) could not be fetched.
2. The "one month of expenses" alternative for the starter fund: recalled from the r/personalfinance wiki, not read.
3. Bogleheads, "Prioritizing investments", as presented in [a Bogle Center chapter talk](https://boglecenter.net/bogleheads-chapter-series-prioritizing-investments/). The [wiki page](https://www.bogleheads.org/wiki/Prioritizing_investments) could not be fetched.
4. [The Money Guy, Financial Order of Operations](https://moneyguy.com/guide/foo/).
5. IRS, [401(k) limit increases to $25,500 for 2027, IRA limit remains $7,500](https://www.irs.gov/newsroom/401k-limit-increases-to-25500-for-2027-ira-limit-remains-7500) (2026: $24,500 and $7,500).
6. IRS, [Rev. Proc. 2026-24](https://www.irs.gov/pub/irs-drop/rp-26-24.pdf) (2027 HSA: $4,500 self-only, $9,000 family) and [Rev. Proc. 2025-19](https://www.irs.gov/pub/irs-drop/rp-25-19.pdf) (2026: $4,400 and $8,750).
7. 15% of gross for retirement: recalled from the r/personalfinance wiki, not read.
8. CFPB, [An essential guide to building an emergency fund](https://www.consumerfinance.gov/an-essential-guide-to-building-an-emergency-fund/).
9. r/financialindependence flowchart, version 4.1 (2019), a modification of the r/personalfinance flowchart, [image](https://i.imgur.com/Vlt0DOR.png). Read 2026-12-05. Its starter fund (the larger of $1,000 and one month of expenses) and employer-match steps match the table above.
10. Fidelity, [How much money should I save for retirement?](https://www.fidelity.com/viewpoints/retirement/how-much-money-should-i-save), read 2027-01-02.
