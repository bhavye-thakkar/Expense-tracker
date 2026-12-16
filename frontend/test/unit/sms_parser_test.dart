import 'package:expense_tracker/services/sms_parser.dart';
import 'package:flutter_test/flutter_test.dart';

final _date = DateTime(2024, 12, 15, 10, 30);

// (name, sender, body, amount, isDebit, merchant, paymentMethod)
const _positives = <(String, String, String, double, bool, String, String)>[
  ('HDFC UPI multi-line', 'AD-HDFCBK',
      'Sent Rs.250.00\nFrom HDFC Bank A/C *1234\nTo SWIGGY\nOn 12/12/24\nRef 434512345678\nNot You?\nCall 18002586161/SMS BLOCK UPI to 7308080808',
      250.0, true, 'Swiggy', 'UPI'),
  ('HDFC UPI to VPA', 'VM-HDFCBK',
      'Rs.1,250.50 debited from a/c **5678 on 12-12-24 to VPA swiggy.upi@axisbank(UPI Ref No 434512345679). Not you? Call on 18002586161 to report',
      1250.50, true, 'Swiggy', 'UPI'),
  ('HDFC credit card', 'AD-HDFCBK',
      'Rs.1,499.00 spent on HDFC Bank Credit Card XX4321 at AMAZON on 2024-12-12:19:22:10. Avl Lmt: Rs.85,000.00. Not you? Call 18002586161 or SMS BLOCK CC 4321 to 7308080808',
      1499.0, true, 'Amazon', 'Credit Card'),
  ('SBI UPI without currency symbol', 'VM-SBIUPI',
      'Dear UPI user A/C X3456 debited by 89.0 on date 13Dec24 trf to ZOMATO Refno 434598765432. If not u? call 1800111109. -SBI',
      89.0, true, 'Zomato', 'UPI'),
  ('SBI ATM withdrawal', 'BZ-SBIINB',
      'Dear Customer, Rs.2000 withdrawn at SBI ATM S1NW000123001 from A/cX3456 on 13Dec24 Transaction Number 2061. Available Balance Rs.10234.56. If not withdrawn by you, forward this SMS to 9223008333 / call 1800111109 -SBI',
      2000.0, true, 'ATM', 'Cash'),
  ('SBI credit card', 'AD-SBICRD',
      'Rs.3,200.00 spent on your SBI Credit Card ending 7788 at DMART AVENUE SUPERMARTS on 13/12/24. Trxn. not done by you? Report at https://sbicard.com/Dispute',
      3200.0, true, 'Dmart Avenue Supermarts', 'Credit Card'),
  ('ICICI UPI (merchant credited)', 'JD-ICICIB',
      'ICICI Bank Acct XX789 debited for Rs 540.00 on 14-Dec-24; Uber India credited. UPI:434567890123. Call 18002662 for dispute. SMS BLOCK 789 to 9215676766.',
      540.0, true, 'Uber India', 'UPI'),
  ('ICICI card with available limit', 'JD-ICICIB',
      'INR 2,450.00 spent using ICICI Bank Card XX9012 on 14-Dec-24 on MYNTRA DESIGNS. Avl Limit: INR 1,12,550.00. If not you, call 1800 2662/SMS BLOCK 9012 to 9215676766',
      2450.0, true, 'Myntra Designs', 'Credit Card'),
  ('Axis UPI multi-line', 'AX-AXISBK',
      'INR 320.00 debited\nA/c no. XX2345\n14-12-24, 20:15:33\nUPI/P2M/434511112222/BLINKIT\nNot you? SMS BLOCKUPI Cust ID to 919951860002\nAxis Bank',
      320.0, true, 'Blinkit', 'UPI'),
  ('Axis debit card', 'AX-AXISBK',
      'INR 899.00 spent on Axis Bank Debit Card XX6789 at BOOKMYSHOW on 15-12-24. Avl Bal INR 23,456.10. Not you? SMS BLOCK 6789 to 919951860002',
      899.0, true, 'Bookmyshow', 'Debit Card'),
  ('Kotak UPI to paytm VPA', 'BZ-KOTAKB',
      'Sent Rs.180.00 from Kotak Bank AC X4321 to zomato@paytm on 15-12-24.UPI Ref 434500001111. Not you, https://kotak.com/KBANKT/Fraud',
      180.0, true, 'Zomato', 'UPI'),
  ('Paytm UPI', 'VK-PAYTMB',
      'Paid Rs.120 to Ramesh Kirana Store from Paytm Payments Bank a/c XX0011. UPI Ref: 434522223333. Queries? Call 01204456456 :PPBL',
      120.0, true, 'Ramesh Kirana Store', 'UPI'),
  ('PhonePe UPI with rupee sign', 'VM-PHONPE',
      '₹ 89 paid to Chai Point via PhonePe UPI. Txn ID T2412151234567. - PhonePe',
      89.0, true, 'Chai Point', 'UPI'),
  ('GPay via Federal Bank', 'AD-FEDBNK',
      'Your A/c XX7777 has been debited with INR 645.50 for UPI txn to BigBasket via Google Pay. Ref 434533334444 - Federal Bank',
      645.50, true, 'BigBasket', 'UPI'),
  ('IMPS transfer to a person', 'BZ-BOBTXN',
      'Rs.5,000.00 debited from A/c XX1234 on 15-12-24 by IMPS to RAHUL SHARMA (IMPS Ref No 434544445555). Avl Bal Rs.12,345.67 - Bank of Baroda',
      5000.0, true, 'Rahul Sharma', 'Bank Transfer'),
  ('Salary credit via NEFT', 'AX-AXISBK',
      'Your A/c XX5678 is credited with INR 75,000.00 on 01-12-24 by NEFT from ACME TECHNOLOGIES PVT LTD. Avl Bal: INR 82,450.00 -Axis Bank',
      75000.0, false, 'Acme Technologies Pvt Ltd', 'Bank Transfer'),
  ('UPI money received', 'BZ-KOTAKB',
      'Received Rs.1,000.00 in your Kotak Bank AC X4321 from john.doe@okicici on 16-12-24.UPI Ref:434566667777.',
      1000.0, false, 'John Doe', 'UPI'),
  ('No merchant falls back to sender', 'AD-HDFCBK',
      'INR 1,000.00 debited from A/c XX1234 on 16-12-24. Avl Bal INR 9,000.00',
      1000.0, true, 'HDFC Bank', 'Others'),
  // Name glued to ".RRN <ref>" with no space: the RRN must not end up in the merchant, and means UPI.
  ('UPI with NAME.RRN', 'AX-BOBTXN',
      'Rs.50.00 debited from A/c XX1234 on 13-12-26 to MANGI LAL GADRI.RRN 534512345678. Not you? Call 18005700',
      50.0, true, 'Mangi Lal Gadri', 'UPI'),
  ('Pan parlour with .RRN:', 'AX-BOBTXN',
      'Rs 20.00 debited from A/c XX1234 to CHAI KI PYALI PAN PARLOUR.RRN:534598761234 on 10-12-26',
      20.0, true, 'Chai Ki Pyali Pan Parlour', 'UPI'),
];

// (name, body) — none of these are completed money movements.
const _negatives = <(String, String)>[
  ('OTP', '123456 is your OTP for txn of Rs.2,999.00 at AMAZON on HDFC Bank Card XX4321. Valid for 5 mins. Do not share it with anyone. -HDFC Bank'),
  ('promo', 'Get 50% off on your first order above Rs.199! Use code FIRST50. Order now on Swiggy. T&C apply'),
  ('autopay reminder', 'Your A/c XX1234 will be debited on 20-12-24 for Rs.649.00 towards NETFLIX autopay mandate. Maintain sufficient balance. -HDFC Bank'),
  ('declined', 'Txn of Rs.15,000.00 on your ICICI Bank Card XX9012 at CROMA has been declined due to insufficient limit.'),
  ('failed UPI', 'Your UPI transaction of Rs.300.00 to swiggy@axisbank has failed. Amount if debited will be refunded within 3 working days.'),
  ('credit limit alert', 'Available credit limit on your SBI Credit Card ending 7788 is Rs.45,200.00 as on 15-Dec-24. Total outstanding Rs.4,800.00.'),
  ('balance alert', 'Avl Bal in your A/c XX1234 is INR 12,345.67 as on 15-12-24 10:00. -Kotak'),
  ('payment due', 'Payment of Rs.4,800.00 for your SBI Credit Card ending 7788 is due on 20-Dec-24. Pay now to avoid late fee.'),
  ('loan offer', 'Congratulations! You have a pre-approved Personal Loan of Rs.5,00,000. Get it credited to your account in 10 mins. Apply now: https://bit.ly/xyz'),
];

void main() {
  group('parseSms positives', () {
    for (final (name, sender, body, amount, isDebit, merchant, method) in _positives) {
      test(name, () {
        final t = parseSms('1', sender, body, _date);
        expect(t, isNotNull, reason: body);
        expect(t!.amount, amount);
        expect(t.isDebit, isDebit);
        expect(t.merchant, merchant);
        expect(t.paymentMethod, method);
        expect(t.date, _date);
        expect(t.raw, body);
      });
    }
  });

  group('parseSms negatives', () {
    for (final (name, body) in _negatives) {
      test(name, () => expect(parseSms('1', 'AD-HDFCBK', body, _date), isNull));
    }
  });

  test('parseAll skips non-transactions and de-dupes same amount/merchant/minute', () {
    const upi = 'Sent Rs.250.00 from Kotak Bank AC X4321 to swiggy@ybl on 15-12-24.UPI Ref 434500001111.';
    final out = parseAll([
      (id: '1', address: 'BZ-KOTAKB', body: upi, date: _date),
      (id: '2', address: 'BZ-KOTAKB', body: upi, date: _date.add(const Duration(seconds: 20))),
      (id: '3', address: 'AD-HDFCBK', body: _negatives.first.$2, date: _date),
      (id: '4', address: 'BZ-KOTAKB', body: upi, date: _date.add(const Duration(hours: 1))),
    ]);
    expect(out.map((t) => t.smsId), ['1', '4']);
  });

  test('describe', () {
    final t = parseSms('1', 'AD-HDFCBK', _positives.first.$3, _date)!;
    expect(describe(t), '₹250.00 at Swiggy via UPI');
  });

  // (name, sender, body, merchant, paymentMethod, tags)
  const emiAndAutoPay = <(String, String, String, String, String, List<String>)>[
    ('NACH loan instalment', 'AD-HDFCBK',
        'Rs.5,000.00 debited from a/c XX1234 on 05-12-24 for ACH D- BAJAJ FINANCE LTD. Avl Bal Rs.10,000.00',
        'Bajaj Finance Ltd', 'Bank Transfer', ['Auto-pay']),
    ('bank EMI', 'VM-HDFCBK',
        'Your EMI of Rs 2,345.00 for Loan A/c XX9876 has been debited on 05-Dec-24. -HDFC Bank',
        'HDFC Bank', 'Others', ['EMI']),
    ('EMI by NACH', 'JD-ICICIB',
        'Dear Customer, EMI of INR 8,500.00 debited from Acct XX789 via NACH towards Loan 12345678 on 05-Dec-24.',
        'ICICI Bank', 'Bank Transfer', ['EMI', 'Auto-pay']),
    ('UPI AutoPay subscription', 'AD-HDFCBK',
        'Rs.199.00 debited from A/c XX1234 for UPI AutoPay mandate NETFLIX. UPI Ref 434500002222',
        'Netflix', 'UPI', ['Auto-pay']),
    ('card standing instruction', 'AD-SBICRD',
        'SI Txn of Rs.649.00 on your SBI Credit Card ending 7788 at SPOTIFY executed on 05/12/24. Avl Lmt Rs.50,000',
        'Spotify', 'Credit Card', ['Auto-pay']),
    ('plain UPI has no tags', 'BZ-KOTAKB',
        'Sent Rs.250.00 from Kotak Bank AC X4321 to achal.stores@ybl on 15-12-24.UPI Ref 434500001111.',
        'Achal Stores', 'UPI', []),
  ];
  group('EMI and auto-pay', () {
    for (final (name, sender, body, merchant, method, tags) in emiAndAutoPay) {
      test(name, () {
        final t = parseSms('1', sender, body, _date)!;
        expect([t.merchant, t.paymentMethod, t.tags], [merchant, method, tags]);
      });
    }
    test('an EMI reminder is still not a payment',
        () => expect(parseSms('1', 'AD-HDFCBK', 'Your EMI of Rs 2,345 is due on 05-Jan-25. Keep balance.', _date), isNull));
  });

  test('accountsIn: by bank and kind, no card numbers, newest balance, most used first', () {
    RawSms sms(String id, String from, String body, int day) =>
        (id: id, address: from, body: body, date: DateTime(2026, 12, day));
    final accounts = accountsIn([
      sms('5', 'BV-INDBNK-S', 'Sent Rs.50.00 from A/c *7295 on 13-12-26 to MANGI LAL GADRI.RRN 534512345678.Avl Bal Rs.69179.49.Not you?', 13),
      sms('4', 'AD-HDFCBK', 'Rs.1,499.00 spent on HDFC Bank Credit Card XX4321 at AMAZON on 2026-12-12. Avl Lmt: Rs.85,000.00.', 12),
      sms('3', 'AX-INDBNK-S', 'Sent Rs.160.00 from A/c *7295 on 11-12-26 to MEDKART A NEW CG ROAD.RRN 534512345679.Avl Bal Rs.68419.49.', 11),
      sms('2', 'AD-HDFCBK', 'Your OTP is 123456', 10),
      sms('1', 'JD-XYZBNK', 'Rs.10.00 debited from a/c XX1111 to SHOP.', 10), // bank we don't know: left out
    ]);
    expect([for (final a in accounts) (a.bank, a.kind, a.balance, a.payments)], [
      ('Indian Bank', 'Account', 69179.49, 2),
      ('HDFC Bank', 'Credit card', 85000.0, 1),
    ]);
    expect(accounts.first.seen, DateTime(2026, 12, 13));
    expect([for (final t in accounts.first.debits) t.merchant], ['Mangi Lal Gadri', 'Medkart A New Cg Road']);
  });
}
