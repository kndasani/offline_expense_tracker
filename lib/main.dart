import 'package:flutter/material.dart';
import 'package:flutter_sms_inbox/flutter_sms_inbox.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin = FlutterLocalNotificationsPlugin();

class ParsedSms {
  final double amount;
  final String type; // 'debit' or 'credit'
  final String category;
  final int isInvestment;

  ParsedSms({
    required this.amount,
    required this.type,
    required this.category,
    required this.isInvestment,
  });
}

class SmsParser {
  static final RegExp _amountRegex = RegExp(
    r"(?:rs\.?|inr|₹)\s*(\d+(?:,\d+)*(?:\.\d+)?)",
    caseSensitive: false,
  );

  static ParsedSms? parse(String rawBody) {
    final String body = rawBody.toLowerCase();

    final bool isDebit = body.contains('debited') ||
        body.contains('spent') ||
        body.contains('paid') ||
        body.contains('sent') ||
        body.contains('withdrawn') ||
        body.contains('purchase');

    final bool isCredit = !isDebit &&
        (body.contains('credited') ||
            body.contains('received') ||
            body.contains('deposited') ||
            body.contains('refund') ||
            body.contains('cashback'));

    if (!isDebit && !isCredit) return null;

    final match = _amountRegex.firstMatch(body);
    if (match == null) return null;

    final String amountStr = match.group(1)?.replaceAll(',', '') ?? '0';
    final double amount = double.tryParse(amountStr) ?? 0;
    if (amount <= 0) return null;

    final String type = isDebit ? 'debit' : 'credit';
    final String category = _detectCategory(body);
    final int isInv = (type == 'debit' && category == 'Investment') ? 1 : 0;

    return ParsedSms(
      amount: amount,
      type: type,
      category: category,
      isInvestment: isInv,
    );
  }

  static String _detectCategory(String body) {
    if (_matchesAny(body, [
      'zerodha', 'groww', 'kite', 'coin', 'kuvera', 'upstox', 'angel',
      'mutual fund', 'sip', 'folio', 'amc', 'cams', 'kfintech', 'ppf',
      'nps', 'etf', 'fixed deposit', ' fd ', 'icici prudential',
      'parag parikh', 'motilal oswal', 'nippon'
    ])) {
      return 'Investment';
    }
    if (_matchesAny(body, [
      'blinkit', 'zepto', 'instamart', 'bigbasket', 'bbnow', 'dmart',
      'jiomart', 'more retail', 'reliance fresh', 'nature\'s basket',
      'country delight', 'grocer', 'supermarket', 'milk'
    ])) {
      return 'Grocery';
    }
    if (_matchesAny(body, [
      'zomato', 'swiggy', 'eatsure', 'dominos', 'pizza', 'mcdonald',
      'kfc', 'starbucks', 'cafe', 'restaurant', 'dining', 'bakery',
      'biryani', 'chai', 'coffee'
    ])) {
      return 'Food';
    }
    if (_matchesAny(body, [
      'electricity', 'bescom', 'water', 'gas', 'igl', 'mgl', 'adani',
      'tata power', 'airtel', 'jio', 'vodafone', 'bsnl', 'broadband',
      'act fibernet', 'recharge', 'dth', 'tata play', 'bill', 'utility',
      'adda', 'maintenance', 'insurance', 'lic', 'credit card', 'emi', 'loan'
    ])) {
      return 'Bills';
    }
    if (_matchesAny(body, [
      'amazon', 'flipkart', 'myntra', 'ajio', 'nykaa', 'meesho',
      'tata cliq', 'croma', 'reliance digital', 'decathlon', 'ikea',
      'store', 'mall', 'mart', 'retail'
    ])) {
      return 'Shopping';
    }
    if (_matchesAny(body, [
      'uber', 'ola', 'rapido', 'namma yatri', 'irctc', 'makemytrip',
      'goibibo', 'indigo', 'air india', 'vistara', 'akasa', 'metro',
      'fastag', 'petrol', 'diesel', 'hpcl', 'bpcl', 'iocl', 'shell', 'fuel'
    ])) {
      return 'Transport';
    }
    return 'Other';
  }

  static bool _matchesAny(String text, List<String> keywords) {
    for (final k in keywords) {
      if (text.contains(k)) return true;
    }
    return false;
  }
}

@pragma('vm:entry-point')
Future<void> backgroundSyncAndNotify() async {
  WidgetsFlutterBinding.ensureInitialized();

  const AndroidInitializationSettings initSettingsAndroid = AndroidInitializationSettings('@mipmap/ic_launcher');
  await flutterLocalNotificationsPlugin.initialize(const InitializationSettings(android: initSettingsAndroid));

  final SmsQuery query = SmsQuery();
  final List<SmsMessage> messages = await query.querySms(kinds: [SmsQueryKind.inbox], count: 400);

  for (var msg in messages) {
    final parsed = SmsParser.parse(msg.body ?? "");
    if (parsed != null) {
      final DateTime d = msg.date ?? DateTime.now();
      final String dayStr = "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";
      final String monthStr = "${d.year}-${d.month.toString().padLeft(2, '0')}";

      await DBHelper.insertExpense(Expense(
        amount: parsed.amount,
        date: dayStr,
        month: monthStr,
        body: msg.body ?? "",
        isInvestment: parsed.isInvestment,
        type: parsed.type,
        category: parsed.category,
      ));
    }
  }

  final DateTime now = DateTime.now();
  final String todayStr = "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
  final List<Expense> allExpenses = await DBHelper.getExpenses();
  double todayTotal = 0;

  for (var e in allExpenses) {
    if (e.date == todayStr && e.type == 'debit' && e.isInvestment == 0 && e.isDuplicate == 0) {
      todayTotal += e.amount;
    }
  }

  const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
    'daily_report',
    'Daily Expense Report',
    importance: Importance.max,
    priority: Priority.high,
  );
  await flutterLocalNotificationsPlugin.show(
    0,
    'Daily Expense Report Ready',
    'Total spend today: ₹${todayTotal.toStringAsFixed(2)}',
    const NotificationDetails(android: androidDetails),
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AndroidAlarmManager.initialize();
  const AndroidInitializationSettings initSettingsAndroid = AndroidInitializationSettings('@mipmap/ic_launcher');
  await flutterLocalNotificationsPlugin.initialize(const InitializationSettings(android: initSettingsAndroid));
  runApp(const ExpenseTrackerApp());
}

class Expense {
  final int? id;
  final double amount;
  final String date;
  final String month;
  final String body;
  int isInvestment;
  final String type;
  final String category;
  int isDuplicate;

  Expense({
    this.id,
    required this.amount,
    required this.date,
    required this.month,
    required this.body,
    this.isInvestment = 0,
    this.type = 'debit',
    this.category = 'Other',
    this.isDuplicate = 0,
  });

  String get displayCategory => isInvestment == 1 ? 'Investment' : category;

  Map<String, dynamic> toMap() => {
        'id': id,
        'amount': amount,
        'date': date,
        'month': month,
        'body': body,
        'isInvestment': isInvestment,
        'type': type,
        'category': category,
        'isDuplicate': isDuplicate,
      };
}

class DBHelper {
  static Database? _db;

  static Future<Database> get db async {
    if (_db != null) return _db!;
    final String path = '${await getDatabasesPath()}/expenses.db';
    _db = await openDatabase(
      path,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE expenses(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            amount REAL,
            date TEXT,
            month TEXT,
            body TEXT UNIQUE,
            isInvestment INTEGER,
            type TEXT DEFAULT 'debit',
            category TEXT DEFAULT 'Other',
            isDuplicate INTEGER DEFAULT 0
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute("ALTER TABLE expenses ADD COLUMN type TEXT DEFAULT 'debit'");
          await db.execute("ALTER TABLE expenses ADD COLUMN category TEXT DEFAULT 'Other'");
        }
        if (oldVersion < 3) {
          await db.execute("ALTER TABLE expenses ADD COLUMN isDuplicate INTEGER DEFAULT 0");
        }
      },
    );
    return _db!;
  }

  static Future<void> insertExpense(Expense exp) async {
    final dbClient = await db;
    await dbClient.insert('expenses', exp.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  static Future<void> refreshUncategorized() async {
    final dbClient = await db;
    final maps = await dbClient.query('expenses', where: "category = ?", whereArgs: ['Other']);
    for (var row in maps) {
      final parsed = SmsParser.parse(row['body'] as String);
      if (parsed != null && (parsed.category != 'Other' || parsed.type != row['type'])) {
        await dbClient.update(
          'expenses',
          {'category': parsed.category, 'type': parsed.type},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }
  }

  static Future<List<Expense>> getExpenses() async {
    final dbClient = await db;
    final maps = await dbClient.query('expenses', orderBy: 'date DESC, id DESC');
    return List.generate(
      maps.length,
      (i) => Expense(
        id: maps[i]['id'] as int?,
        amount: (maps[i]['amount'] as num).toDouble(),
        date: maps[i]['date'] as String,
        month: maps[i]['month'] as String,
        body: maps[i]['body'] as String,
        isInvestment: (maps[i]['isInvestment'] as int?) ?? 0,
        type: (maps[i]['type'] as String?) ?? 'debit',
        category: (maps[i]['category'] as String?) ?? 'Other',
        isDuplicate: (maps[i]['isDuplicate'] as int?) ?? 0,
      ),
    );
  }

  static Future<void> toggleInvestment(int id, int currentVal) async {
    final dbClient = await db;
    await dbClient.update(
      'expenses',
      {'isInvestment': currentVal == 0 ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> toggleDuplicate(int id, int currentVal) async {
    final dbClient = await db;
    await dbClient.update(
      'expenses',
      {'isDuplicate': currentVal == 0 ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}

class ExpenseTrackerApp extends StatelessWidget {
  const ExpenseTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Offline expense tracker',
      theme: ThemeData(primarySwatch: Colors.teal, useMaterial3: true),
      home: const HomePage(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _currentIndex = 0;
  bool _isLoading = false;
  List<Expense> _expenses = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    await DBHelper.refreshUncategorized();
    _expenses = await DBHelper.getExpenses();
    setState(() => _isLoading = false);
  }

  Future<void> _scheduleDailyReport() async {
    await Permission.notification.request();
    await Permission.scheduleExactAlarm.request();

    final DateTime now = DateTime.now();
    DateTime scheduledDate = DateTime(now.year, now.month, now.day, 23, 0);
    if (now.isAfter(scheduledDate)) scheduledDate = scheduledDate.add(const Duration(days: 1));

    await AndroidAlarmManager.periodic(
      const Duration(days: 1),
      0,
      backgroundSyncAndNotify,
      startAt: scheduledDate,
      exact: true,
      wakeup: true,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('11 PM Daily Report Scheduled!')),
    );
  }

  Future<void> _syncSms() async {
    final permission = await Permission.sms.status;
    if (permission.isGranted || await Permission.sms.request().isGranted) {
      setState(() => _isLoading = true);
      final List<SmsMessage> messages = await SmsQuery().querySms(kinds: [SmsQueryKind.inbox], count: 2000);

      for (var msg in messages) {
        final parsed = SmsParser.parse(msg.body ?? "");
        if (parsed != null) {
          final DateTime d = msg.date ?? DateTime.now();
          final String dayStr = "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";
          final String monthStr = "${d.year}-${d.month.toString().padLeft(2, '0')}";

          await DBHelper.insertExpense(Expense(
            amount: parsed.amount,
            date: dayStr,
            month: monthStr,
            body: msg.body ?? "",
            isInvestment: parsed.isInvestment,
            type: parsed.type,
            category: parsed.category,
          ));
        }
      }
      await _loadData();
    }
  }

  Widget _buildSummary(bool isMonthly) {
    final Map<String, double> spentMap = {};
    final Map<String, double> investedMap = {};
    final Map<String, double> creditedMap = {};

    for (var e in _expenses) {
      if (e.isDuplicate == 1) continue;

      final String key = isMonthly ? e.month : e.date;
      if (e.type == 'credit') {
        creditedMap[key] = (creditedMap[key] ?? 0) + e.amount;
      } else if (e.isInvestment == 1) {
        investedMap[key] = (investedMap[key] ?? 0) + e.amount;
      } else {
        spentMap[key] = (spentMap[key] ?? 0) + e.amount;
      }
    }

    final List<String> keys = spentMap.keys
        .toSet()
        .union(investedMap.keys.toSet())
        .union(creditedMap.keys.toSet())
        .toList()
      ..sort((a, b) => b.compareTo(a));

    if (keys.isEmpty) {
      return const Center(child: Text("No transactions recorded. Tap Sync to scan SMS."));
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: keys.length,
      itemBuilder: (context, index) {
        final String key = keys[index];
        final double spent = spentMap[key] ?? 0;
        final double invested = investedMap[key] ?? 0;
        final double credited = creditedMap[key] ?? 0;

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => FilteredTransactionsPage(
                    filterKey: key,
                    isMonthly: isMonthly,
                  ),
                ),
              ).then((_) => _loadData());
            },
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          key,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: Colors.grey.shade600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'SPENT',
                                    style: TextStyle(fontSize: 10, color: Colors.grey.shade600, letterSpacing: 0.5),
                                  ),
                                  Text(
                                    '₹${spent.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.redAccent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'INVESTED',
                                    style: TextStyle(fontSize: 10, color: Colors.grey.shade600, letterSpacing: 0.5),
                                  ),
                                  Text(
                                    '₹${invested.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.green,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (credited > 0) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Credited: + ₹${credited.toStringAsFixed(0)}',
                            style: TextStyle(fontSize: 12, color: Colors.teal.shade700, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: Colors.grey.shade400),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTransactions() {
    if (_expenses.isEmpty) {
      return const Center(child: Text("No transactions recorded. Tap Sync to scan SMS."));
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: _expenses.length,
      itemBuilder: (context, index) {
        final item = _expenses[index];
        return ExpandableTransactionCard(
          expense: item,
          onToggleInvestment: () async {
            await DBHelper.toggleInvestment(item.id!, item.isInvestment);
            _loadData();
          },
          onToggleDuplicate: () async {
            await DBHelper.toggleDuplicate(item.id!, item.isDuplicate);
            _loadData();
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Expense Tracker'),
        actions: [
          IconButton(icon: const Icon(Icons.alarm_on), tooltip: 'Schedule 11 PM Report', onPressed: _scheduleDailyReport),
          IconButton(icon: const Icon(Icons.sync), tooltip: 'Scan SMS Now', onPressed: _syncSms),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _currentIndex == 0
              ? _buildSummary(false)
              : _currentIndex == 1
                  ? _buildSummary(true)
                  : _buildTransactions(),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (i) => setState(() => _currentIndex = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.calendar_today), label: 'Daily'),
          BottomNavigationBarItem(icon: Icon(Icons.calendar_month), label: 'Monthly'),
          BottomNavigationBarItem(icon: Icon(Icons.list), label: 'Transactions'),
        ],
      ),
    );
  }
}

class FilteredTransactionsPage extends StatefulWidget {
  final String filterKey;
  final bool isMonthly;

  const FilteredTransactionsPage({
    super.key,
    required this.filterKey,
    required this.isMonthly,
  });

  @override
  State<FilteredTransactionsPage> createState() => _FilteredTransactionsPageState();
}

class _FilteredTransactionsPageState extends State<FilteredTransactionsPage> {
  List<Expense> _filtered = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadFiltered();
  }

  Future<void> _loadFiltered() async {
    final all = await DBHelper.getExpenses();
    setState(() {
      _filtered = all.where((e) => (widget.isMonthly ? e.month : e.date) == widget.filterKey).toList();
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.filterKey),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _filtered.isEmpty
              ? const Center(child: Text('No transactions found.'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: _filtered.length,
                  itemBuilder: (context, index) {
                    final item = _filtered[index];
                    return ExpandableTransactionCard(
                      expense: item,
                      onToggleInvestment: () async {
                        await DBHelper.toggleInvestment(item.id!, item.isInvestment);
                        _loadFiltered();
                      },
                      onToggleDuplicate: () async {
                        await DBHelper.toggleDuplicate(item.id!, item.isDuplicate);
                        _loadFiltered();
                      },
                    );
                  },
                ),
    );
  }
}

class ExpandableTransactionCard extends StatefulWidget {
  final Expense expense;
  final VoidCallback onToggleInvestment;
  final VoidCallback onToggleDuplicate;

  const ExpandableTransactionCard({
    super.key,
    required this.expense,
    required this.onToggleInvestment,
    required this.onToggleDuplicate,
  });

  @override
  State<ExpandableTransactionCard> createState() => _ExpandableTransactionCardState();
}

class _ExpandableTransactionCardState extends State<ExpandableTransactionCard> {
  bool _expanded = false;

  Color _categoryColor(String category) {
    switch (category) {
      case 'Investment':
        return Colors.green;
      case 'Food':
        return Colors.orange;
      case 'Grocery':
        return Colors.lightGreen.shade700;
      case 'Bills':
        return Colors.blue;
      case 'Shopping':
        return Colors.purple;
      case 'Transport':
        return Colors.indigo;
      default:
        return Colors.blueGrey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.expense;
    final bool isCredit = e.type == 'credit';
    final bool isDup = e.isDuplicate == 1;
    final Color amountColor = isDup
        ? Colors.grey
        : (isCredit ? Colors.green.shade700 : Colors.redAccent);
    final String sign = isCredit ? '+' : '-';
    final Color catColor = isDup ? Colors.grey : _categoryColor(e.displayCategory);

    return Card(
      color: isDup ? Colors.grey.shade200 : null,
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '$sign ₹${e.amount.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: amountColor,
                                decoration: isDup ? TextDecoration.lineThrough : null,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: amountColor.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isCredit ? 'CREDIT' : 'DEBIT',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: amountColor,
                                ),
                              ),
                            ),
                            if (isDup)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.orange.withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'DUPLICATE',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.orange.shade900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: catColor.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                e.displayCategory,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: catColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              e.date,
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              _expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                              size: 16,
                              color: Colors.grey.shade500,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isCredit && !isDup) ...[
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: widget.onToggleInvestment,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            decoration: BoxDecoration(
                              color: e.isInvestment == 1 ? Colors.green.withOpacity(0.12) : Colors.grey.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  e.isInvestment == 1 ? Icons.trending_up : Icons.money_off,
                                  color: e.isInvestment == 1 ? Colors.green : Colors.grey.shade700,
                                  size: 18,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  e.isInvestment == 1 ? 'Invest' : 'Spend',
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: widget.onToggleDuplicate,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          decoration: BoxDecoration(
                            color: isDup ? Colors.orange.withOpacity(0.2) : Colors.grey.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.content_copy,
                                color: isDup ? Colors.orange.shade900 : Colors.grey.shade700,
                                size: 18,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Dup',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: isDup ? Colors.orange.shade900 : Colors.black87,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (_expanded) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isDup ? Colors.white70 : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    e.body,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}