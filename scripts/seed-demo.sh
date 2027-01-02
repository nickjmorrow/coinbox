#!/bin/sh
# Fills a scratch database with a small invented budget, to look at the apps. Usage: scripts/seed-demo.sh /tmp/coinbox-demo.sqlite
set -e
db="${1:?usage: seed-demo.sh <database file>}"
rm -f "$db" "$db-wal" "$db-shm"
cb="$(cd "$(dirname "$0")/.." && pwd)/CLI/.build/release/coinbox"
c() { "$cb" "$@" --db "$db" >/dev/null; }
month="${MONTH:-$(date +%Y-%m)}"
prev="$(date -v-1m +%Y-%m)"
c account put --json '{"id":"chk","name":"Checking","kind":"checking"}'
c account put --json '{"id":"sav","name":"Savings","kind":"savings"}'
c account put --json '{"id":"visa","name":"Visa","kind":"creditCard"}'
c account put --json '{"id":"mort","name":"Mortgage","kind":"mortgage"}'
c category-group put --json '{"id":"bills","name":"Bills","order":1}'
c category-group put --json '{"id":"life","name":"Everyday","order":2}'
for row in "rent:bills:Rent" "power:bills:Electric" "groc:life:Groceries" "eat:life:Eating out" "fun:life:Fun"; do
  id="${row%%:*}"; rest="${row#*:}"; g="${rest%%:*}"; n="${rest#*:}"
  c category put --json "{\"id\":\"$id\",\"groupID\":\"$g\",\"name\":\"$n\"}"
done
c target put --json '{"categoryID":"rent","amount":1400000,"cadence":{"type":"monthly","day":1}}'
c target put --json '{"categoryID":"power","amount":90000,"cadence":{"type":"monthly","day":15}}'
c target put --json '{"categoryID":"groc","amount":150000,"cadence":{"type":"weekly","isoWeekday":6}}'
c transaction put --json "{\"id\":\"i1\",\"accountID\":\"chk\",\"date\":\"$prev-01\",\"amount\":4200000,\"categoryID\":\"ready-to-assign\",\"cleared\":\"reconciled\",\"rawPayee\":\"PAYROLL\"}"
c transaction put --json "{\"id\":\"i2\",\"accountID\":\"chk\",\"date\":\"$month-01\",\"amount\":4200000,\"categoryID\":\"ready-to-assign\",\"cleared\":\"cleared\",\"rawPayee\":\"PAYROLL\"}"
c transaction put --json "{\"id\":\"s1\",\"accountID\":\"sav\",\"date\":\"$prev-01\",\"amount\":2500000,\"categoryID\":\"ready-to-assign\",\"cleared\":\"reconciled\"}"
c transaction put --json "{\"id\":\"v0\",\"accountID\":\"visa\",\"date\":\"$prev-01\",\"amount\":-600000,\"cleared\":\"reconciled\",\"memo\":\"Starting Balance\"}"
c assign rent "$prev" 1400 ; c assign power "$prev" 90 ; c assign groc "$prev" 600 ; c assign fun "$prev" 200 ; c assign eat "$prev" 150
c assign rent "$month" 1400 ; c assign groc "$month" 300 ; c assign power "$month" 40
c transaction put --json "{\"id\":\"r1\",\"accountID\":\"chk\",\"date\":\"$month-01\",\"amount\":-1400000,\"categoryID\":\"rent\",\"cleared\":\"cleared\",\"rawPayee\":\"LANDLORD LLC\"}"
c transaction put --json "{\"id\":\"g1\",\"accountID\":\"visa\",\"date\":\"$month-03\",\"amount\":-86400,\"categoryID\":\"groc\",\"cleared\":\"cleared\",\"rawPayee\":\"TRADER JOES #4\"}"
c transaction put --json "{\"id\":\"g2\",\"accountID\":\"chk\",\"date\":\"$month-04\",\"amount\":-23150,\"categoryID\":\"groc\",\"cleared\":\"cleared\",\"rawPayee\":\"CORNER MARKET\"}"
c transaction put --json "{\"id\":\"e1\",\"accountID\":\"visa\",\"date\":\"$month-05\",\"amount\":-61000,\"categoryID\":\"eat\",\"cleared\":\"uncleared\",\"approved\":false,\"rawPayee\":\"SUSHI PLACE\"}"
c transaction put --json "{\"id\":\"u1\",\"accountID\":\"chk\",\"date\":\"$month-06\",\"amount\":-5400,\"approved\":false,\"rawPayee\":\"STARBUCKS #1182\"}"
c transaction put --json "{\"id\":\"u2\",\"accountID\":\"chk\",\"date\":\"$month-06\",\"amount\":-71200,\"approved\":false,\"rawPayee\":\"CITY POWER AND LIGHT\"}"
c rule put-many --json '[{"id":"ru1","name":"Coffee","payee":{"mode":"contains","text":"starbucks"},"actions":{"renamePayee":"Starbucks","categoryID":"eat","approve":true}},{"id":"ru2","name":"Electric","payee":{"mode":"contains","text":"power and light"},"actions":{"renamePayee":"City Power","categoryID":"power"}}]'
# Invented subscriptions: steady charges on Checking (one stopped, one moved to the Visa) for the subscriptions and card screens.
c category put --json '{"id":"subs","groupID":"life","name":"Subscriptions"}'
sub() { c transaction put --json "{\"id\":\"$1\",\"accountID\":\"$2\",\"date\":\"$3\",\"amount\":-$4,\"categoryID\":\"subs\",\"cleared\":\"cleared\",\"rawPayee\":\"$5\"}"; }
for i in 1 2 3 4 5; do
  m="$(date -v-${i}m +%Y-%m)"
  sub "st$i" chk "$m-14" 15490 "Streamly"
  sub "cl$i" chk "$m-02" 2990 "Cloud Locker"
  sub "gy$i" chk "$m-20" 45000 "Gym Club"
  sub "mb$i" visa "$m-09" 10990 "Music Box"
  if [ "$i" -ge 3 ]; then sub "pp$i" chk "$m-05" 9990 "Photo Pro"; else sub "pp$i" visa "$m-05" 9990 "Photo Pro"; fi
done
for d in 100 86 72 58 44; do sub "mk$d" chk "$(date -v-${d}d +%Y-%m-%d)" 64000 "Meal Kit"; done
sub nd1 chk "$(date -v-23m +%Y-%m)-02" 120000 "Newsdaily"
sub nd2 chk "$(date -v-11m +%Y-%m)-02" 120000 "Newsdaily"
c card-updated --account chk "raw:cloudlocker"
# Invented pay, six earlier months of spending, one big purchase and two goals, for the forecast.
c account put --json '{"id":"ira","name":"Roth IRA","kind":"asset","onBudget":false}'
next="$(date -v+6d +%Y-%m-%d)"
c income put --json "{\"id\":\"job\",\"name\":\"Example Co\",\"netPay\":2100000,\"grossPay\":3000000,\"cadence\":{\"type\":\"biweekly\"},\"nextPayDate\":\"$next\",\"depositAccountID\":\"chk\",\"deductions\":[{\"kind\":\"retirement\",\"name\":\"401(k)\",\"amount\":120000,\"employerAmount\":90000,\"fullMatchAmount\":120000}]}"
c card-terms put --account visa --apr 22 --minimum 35
spent() { c transaction put --json "{\"id\":\"$1\",\"accountID\":\"chk\",\"date\":\"$2\",\"amount\":-$3,\"categoryID\":\"$4\",\"cleared\":\"cleared\",\"rawPayee\":\"$5\"}"; }
for i in 1 2 3 4 5 6; do
  m="$(date -v-${i}m +%Y-%m)"
  spent "hr$i" "$m-01" 1400000 rent "LANDLORD LLC"
  spent "hg$i" "$m-08" $((520000 + i * 9000)) groc "CORNER MARKET"
  spent "he$i" "$m-16" $((140000 + i * 4000)) eat "SUSHI PLACE"
  spent "hp$i" "$m-15" 90000 power "CITY POWER AND LIGHT"
  c transaction put --json "{\"id\":\"hi$i\",\"accountID\":\"chk\",\"date\":\"$m-03\",\"amount\":1900000,\"categoryID\":\"ready-to-assign\",\"cleared\":\"cleared\",\"rawPayee\":\"PAYROLL\"}"
done
spent big1 "$(date -v-3m +%Y-%m)-21" 1850000 fun "FURNITURE BARN"
c forecast settings --json "{\"goals\":[{\"id\":\"trip\",\"name\":\"Summer trip\",\"amount\":4000000,\"due\":\"$(date -v+14m +%Y-%m-%d)\"},{\"id\":\"bike\",\"name\":\"New bike\",\"amount\":1500000}]}"
echo "seeded $db"
