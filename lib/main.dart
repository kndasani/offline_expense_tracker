import 'package:flutter/material.dart';
import 'package:flutter_sms_inbox/flutter_sms_inbox.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';

typedef TripExclusionsMap = Map<int, Set<int>>;

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

String formatIsoDate(DateTime d) {
  return "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";
}

class CategoryUtils {
  static Color colorFor(String category) {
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
}

class CurrencyConfig {
  final String code;
  final String name;
  final String symbol;
  final String locale;
  final int decimalDigits;

  const CurrencyConfig({
    required this.code,
    required this.name,
    required this.symbol,
    required this.locale,
    this.decimalDigits = 2,
  });
}

class CurrencyFormatter {
  static const String defaultCode = 'INR';

  static const List<CurrencyConfig> supportedCurrencies = [
    CurrencyConfig(code: 'INR', name: 'Indian Rupee', symbol: '₹', locale: 'en_IN', decimalDigits: 2),
    CurrencyConfig(code: 'USD', name: 'US Dollar', symbol: r'$', locale: 'en_US', decimalDigits: 2),
    CurrencyConfig(code: 'EUR', name: 'Euro', symbol: '€', locale: 'de_DE', decimalDigits: 2),
    CurrencyConfig(code: 'GBP', name: 'British Pound', symbol: '£', locale: 'en_GB', decimalDigits: 2),
    CurrencyConfig(code: 'AED', name: 'UAE Dirham', symbol: 'AED ', locale: 'en_AE', decimalDigits: 2),
    CurrencyConfig(code: 'SGD', name: 'Singapore Dollar', symbol: r'S$', locale: 'en_SG', decimalDigits: 2),
    CurrencyConfig(code: 'AUD', name: 'Australian Dollar', symbol: r'A$', locale: 'en_AU', decimalDigits: 2),
    CurrencyConfig(code: 'CAD', name: 'Canadian Dollar', symbol: r'CA$', locale: 'en_CA', decimalDigits: 2),
    CurrencyConfig(code: 'JPY', name: 'Japanese Yen', symbol: '¥', locale: 'ja_JP', decimalDigits: 0),
  ];

  static CurrencyConfig getConfig(String code) {
    return supportedCurrencies.firstWhere(
      (c) => c.code == code,
      orElse: () => supportedCurrencies.first,
    );
  }

  static String format(double amount, String currencyCode, {int? decimals}) {
    final config = getConfig(currencyCode);
    final int fractionDigits = decimals ?? config.decimalDigits;
    final formatter = NumberFormat.currency(
      locale: config.locale,
      name: config.code,
      symbol: config.symbol,
      decimalDigits: fractionDigits,
    );
    return formatter.format(amount).trim();
  }
}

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
    r"(?:rs\.?|inr|₹|usd|\$|eur|€|gbp|£|aed|sgd)\s*(\d+(?:,\d+)*(?:\.\d+)?)",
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
      'jiomart', 'more retail', 'reliance fresh', "nature's basket",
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

  static Future<void> syncInboxToDb({int count = 500}) async {
    final SmsQuery query = SmsQuery();
    final List<SmsMessage> messages = await query.querySms(
      kinds: [SmsQueryKind.inbox],
      count: count,
    );

    for (var msg in messages) {
      final parsed = parse(msg.body ?? "");
      if (parsed != null) {
        final DateTime d = msg.date ?? DateTime.now();
        final String dayStr = formatIsoDate(d);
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
  }
}

class ReportSettings {
  final bool enabled;
  final String frequency; // 'daily', 'weekly', 'monthly'
  final int hour;
  final int minute;

  const ReportSettings({
    required this.enabled,
    required this.frequency,
    required this.hour,
    required this.minute,
  });
}

class ReportScheduler {
  static const int alarmId = 0;

  static DateTime computeNextRun(ReportSettings settings, {bool afterTrigger = false}) {
    final DateTime now = DateTime.now();
    DateTime candidate = DateTime(now.year, now.month, now.day, settings.hour, settings.minute);

    if (settings.frequency == 'daily') {
      if (afterTrigger || !candidate.isAfter(now)) {
        candidate = DateTime(now.year, now.month, now.day + 1, settings.hour, settings.minute);
      }
    } else if (settings.frequency == 'weekly') {
      if (afterTrigger) {
        candidate = DateTime(now.year, now.month, now.day + 7, settings.hour, settings.minute);
      } else if (!candidate.isAfter(now)) {
        candidate = DateTime(now.year, now.month, now.day + 1, settings.hour, settings.minute);
      }
    } else if (settings.frequency == 'monthly') {
      if (afterTrigger || !candidate.isAfter(now)) {
        final int nextYear = now.month == 12 ? now.year + 1 : now.year;
        final int nextMonth = now.month == 12 ? 1 : now.month + 1;
        final int maxDay = DateTime(nextYear, nextMonth + 1, 0).day;
        final int targetDay = now.day > maxDay ? maxDay : now.day;
        candidate = DateTime(nextYear, nextMonth, targetDay, settings.hour, settings.minute);
      }
    }

    return candidate;
  }

  static Future<DateTime?> applySchedule(ReportSettings settings, {bool afterTrigger = false}) async {
    await AndroidAlarmManager.cancel(alarmId);
    if (!settings.enabled) return null;

    final DateTime nextRun = computeNextRun(settings, afterTrigger: afterTrigger);
    await AndroidAlarmManager.oneShotAt(
      nextRun,
      alarmId,
      backgroundSyncAndNotify,
      exact: true,
      wakeup: true,
      rescheduleOnReboot: true,
    );
    return nextRun;
  }
}

@pragma('vm:entry-point')
Future<void> backgroundSyncAndNotify() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AndroidAlarmManager.initialize();

  const AndroidInitializationSettings initSettingsAndroid =
      AndroidInitializationSettings('@mipmap/ic_launcher');
  await flutterLocalNotificationsPlugin.initialize(
    const InitializationSettings(android: initSettingsAndroid),
  );

  final ReportSettings settings = await DBHelper.getReportSettings();
  if (!settings.enabled) return;

  final String currencyCode = await DBHelper.getCurrency();

  await SmsParser.syncInboxToDb(count: 1000);

  final DateTime now = DateTime.now();
  final String todayStr = formatIsoDate(now);
  final String currentMonthStr = "${now.year}-${now.month.toString().padLeft(2, '0')}";
  final String weekStartStr = formatIsoDate(now.subtract(const Duration(days: 6)));

  final List<Expense> allExpenses = await DBHelper.getExpenses();
  double totalSpent = 0;
  double totalInvested = 0;

  for (var e in allExpenses) {
    if (e.isDuplicate == 1 || e.type != 'debit') continue;

    bool inRange = false;
    if (settings.frequency == 'daily') {
      inRange = (e.date == todayStr);
    } else if (settings.frequency == 'weekly') {
      inRange = (e.date.compareTo(weekStartStr) >= 0 && e.date.compareTo(todayStr) <= 0);
    } else if (settings.frequency == 'monthly') {
      inRange = (e.month == currentMonthStr);
    }

    if (inRange) {
      if (e.isInvestment == 1) {
        totalInvested += e.amount;
      } else {
        totalSpent += e.amount;
      }
    }
  }

  String title = 'Daily Expense Report';
  String periodLabel = 'today';
  if (settings.frequency == 'weekly') {
    title = 'Weekly Expense Report';
    periodLabel = 'in the last 7 days';
  } else if (settings.frequency == 'monthly') {
    title = 'Monthly Expense Report';
    periodLabel = 'this month';
  }

  final String formattedSpent = CurrencyFormatter.format(totalSpent, currencyCode, decimals: 0);
  final String formattedInvested = CurrencyFormatter.format(totalInvested, currencyCode, decimals: 0);
  final String investSuffix = totalInvested > 0 ? ' | Invested: $formattedInvested' : '';
  final String body = 'Total spent $periodLabel: $formattedSpent$investSuffix';

  const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
    'expense_reports',
    'Scheduled Expense Reports',
    importance: Importance.max,
    priority: Priority.high,
  );
  await flutterLocalNotificationsPlugin.show(
    0,
    title,
    body,
    const NotificationDetails(android: androidDetails),
  );

  await ReportScheduler.applySchedule(settings, afterTrigger: true);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AndroidAlarmManager.initialize();
  const AndroidInitializationSettings initSettingsAndroid =
      AndroidInitializationSettings('@mipmap/ic_launcher');
  await flutterLocalNotificationsPlugin.initialize(
    const InitializationSettings(android: initSettingsAndroid),
  );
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

  String get displayCategory {
    if (isInvestment == 1) return 'Investment';
    return category == 'Investment' ? 'Other' : category;
  }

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

class Trip {
  final int? id;
  final String name;
  final String startDate; // YYYY-MM-DD
  final String? endDate; // YYYY-MM-DD or null while active
  final int isActive;

  const Trip({
    this.id,
    required this.name,
    required this.startDate,
    this.endDate,
    this.isActive = 1,
  });

  bool containsDate(String date) {
    if (date.compareTo(startDate) < 0) return false;
    if (endDate != null && date.compareTo(endDate!) > 0) return false;
    return true;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'startDate': startDate,
        'endDate': endDate,
        'isActive': isActive,
      };
}

class DBHelper {
  static Database? _db;

  static Future<Database> get db async {
    if (_db != null) return _db!;
    final String path = '${await getDatabasesPath()}/expenses.db';
    _db = await openDatabase(
      path,
      version: 5,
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
        await db.execute('''
          CREATE TABLE settings(
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE trips(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            startDate TEXT NOT NULL,
            endDate TEXT,
            isActive INTEGER DEFAULT 1
          )
        ''');
        await db.execute('''
          CREATE TABLE trip_exclusions(
            tripId INTEGER NOT NULL,
            expenseId INTEGER NOT NULL,
            PRIMARY KEY (tripId, expenseId)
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
        if (oldVersion < 4) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS settings(
              key TEXT PRIMARY KEY,
              value TEXT
            )
          ''');
        }
        if (oldVersion < 5) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS trips(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              startDate TEXT NOT NULL,
              endDate TEXT,
              isActive INTEGER DEFAULT 1
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS trip_exclusions(
              tripId INTEGER NOT NULL,
              expenseId INTEGER NOT NULL,
              PRIMARY KEY (tripId, expenseId)
            )
          ''');
        }
      },
    );
    return _db!;
  }

  static Future<void> saveCurrency(String code) async {
    final dbClient = await db;
    await dbClient.insert(
      'settings',
      {'key': 'currency_code', 'value': code},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<String> getCurrency() async {
    final dbClient = await db;
    final maps = await dbClient.query(
      'settings',
      where: 'key = ?',
      whereArgs: ['currency_code'],
    );
    if (maps.isEmpty) return CurrencyFormatter.defaultCode;
    return (maps.first['value'] as String?) ?? CurrencyFormatter.defaultCode;
  }

  static Future<void> saveReportSettings(ReportSettings settings) async {
    final dbClient = await db;
    final entries = {
      'report_enabled': settings.enabled ? '1' : '0',
      'report_frequency': settings.frequency,
      'report_hour': settings.hour.toString(),
      'report_minute': settings.minute.toString(),
    };
    for (final entry in entries.entries) {
      await dbClient.insert(
        'settings',
        {'key': entry.key, 'value': entry.value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  static Future<ReportSettings> getReportSettings() async {
    final dbClient = await db;
    final maps = await dbClient.query('settings');
    final Map<String, String> kv = {
      for (var row in maps) row['key'] as String: row['value'] as String,
    };

    return ReportSettings(
      enabled: kv['report_enabled'] == '1',
      frequency: kv['report_frequency'] ?? 'daily',
      hour: int.tryParse(kv['report_hour'] ?? '23') ?? 23,
      minute: int.tryParse(kv['report_minute'] ?? '0') ?? 0,
    );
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

  static Future<int> startTrip(String name, String startDate) async {
    final dbClient = await db;
    return await dbClient.insert('trips', {
      'name': name.trim(),
      'startDate': startDate,
      'endDate': null,
      'isActive': 1,
    });
  }

  static Future<void> endTrip(int tripId, String endDate) async {
    final dbClient = await db;
    await dbClient.update(
      'trips',
      {'endDate': endDate, 'isActive': 0},
      where: 'id = ?',
      whereArgs: [tripId],
    );
  }

  static Future<void> deleteTrip(int tripId) async {
    final dbClient = await db;
    await dbClient.delete('trip_exclusions', where: 'tripId = ?', whereArgs: [tripId]);
    await dbClient.delete('trips', where: 'id = ?', whereArgs: [tripId]);
  }

  static Future<List<Trip>> getTrips() async {
    final dbClient = await db;
    final maps = await dbClient.query('trips', orderBy: 'isActive DESC, startDate DESC, id DESC');
    return List.generate(
      maps.length,
      (i) => Trip(
        id: maps[i]['id'] as int?,
        name: maps[i]['name'] as String,
        startDate: maps[i]['startDate'] as String,
        endDate: maps[i]['endDate'] as String?,
        isActive: (maps[i]['isActive'] as int?) ?? 0,
      ),
    );
  }

  static Future<Trip?> getActiveTrip() async {
    final dbClient = await db;
    final maps = await dbClient.query(
      'trips',
      where: 'isActive = 1',
      orderBy: 'id DESC',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    final row = maps.first;
    return Trip(
      id: row['id'] as int?,
      name: row['name'] as String,
      startDate: row['startDate'] as String,
      endDate: row['endDate'] as String?,
      isActive: (row['isActive'] as int?) ?? 1,
    );
  }

  static Future<Set<int>> getTripExcludedIds(int tripId) async {
    final dbClient = await db;
    final maps = await dbClient.query(
      'trip_exclusions',
      columns: ['expenseId'],
      where: 'tripId = ?',
      whereArgs: [tripId],
    );
    return maps.map((r) => r['expenseId'] as int).toSet();
  }

  static Future<TripExclusionsMap> getAllTripExclusions() async {
    final dbClient = await db;
    final maps = await dbClient.query('trip_exclusions');
    final Map<int, Set<int>> result = {};
    for (final row in maps) {
      final int tId = row['tripId'] as int;
      final int eId = row['expenseId'] as int;
      result.putIfAbsent(tId, () => <int>{}).add(eId);
    }
    return result;
  }

  static Future<void> toggleTripExclusion(int tripId, int expenseId, bool currentlyExcluded) async {
    final dbClient = await db;
    if (currentlyExcluded) {
      await dbClient.delete(
        'trip_exclusions',
        where: 'tripId = ? AND expenseId = ?',
        whereArgs: [tripId, expenseId],
      );
    } else {
      await dbClient.insert(
        'trip_exclusions',
        {'tripId': tripId, 'expenseId': expenseId},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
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

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _currentIndex = 0;
  bool _isSyncing = false;
  DateTime? _lastSyncTime;
  List<Expense> _expenses = [];
  List<Trip> _trips = [];
  Trip? _activeTrip;
  Map<int, Set<int>> _tripExclusions = {};
  String _currencyCode = CurrencyFormatter.defaultCode;
  ReportSettings _reportSettings = const ReportSettings(
    enabled: false,
    frequency: 'daily',
    hour: 23,
    minute: 0,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initAndSync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_lastSyncTime != null && DateTime.now().difference(_lastSyncTime!).inSeconds < 4) {
        return;
      }
      _syncSms(requestPermission: false);
    }
  }

  Future<void> _initAndSync() async {
    _currencyCode = await DBHelper.getCurrency();
    _reportSettings = await DBHelper.getReportSettings();
    await _reloadFromDb();
    await _syncSms(requestPermission: true);
  }

  Future<void> _reloadFromDb() async {
    await DBHelper.refreshUncategorized();
    final items = await DBHelper.getExpenses();
    final trips = await DBHelper.getTrips();
    final exclusions = await DBHelper.getAllTripExclusions();
    Trip? active;
    for (final t in trips) {
      if (t.isActive == 1) {
        active = t;
        break;
      }
    }
    if (!mounted) return;
    setState(() {
      _expenses = items;
      _trips = trips;
      _activeTrip = active;
      _tripExclusions = exclusions;
    });
  }

  Future<void> _syncSms({bool requestPermission = true}) async {
    if (_isSyncing) return;
    _isSyncing = true;
    if (mounted) setState(() {});

    try {
      var status = await Permission.sms.status;
      if (!status.isGranted && requestPermission) {
        status = await Permission.sms.request();
      }

      if (status.isGranted) {
        final int scanCount = _expenses.isEmpty ? 2000 : 400;
        await SmsParser.syncInboxToDb(count: scanCount);
        await _reloadFromDb();
      }
    } finally {
      _lastSyncTime = DateTime.now();
      _isSyncing = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _openStartTripDialog() async {
    final Map<String, String>? result = await showDialog(
      context: context,
      builder: (_) => const _StartTripDialog(),
    );
    if (result == null) return;
    await DBHelper.startTrip(result['name']!, result['startDate']!);
    await _reloadFromDb();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Trip "${result['name']}" started!')),
    );
  }

  Future<void> _openEndTripDialog(Trip trip) async {
    final String? endDate = await showDialog<String>(
      context: context,
      builder: (_) => _EndTripDialog(trip: trip),
    );
    if (endDate == null || trip.id == null) return;
    await DBHelper.endTrip(trip.id!, endDate);
    await _reloadFromDb();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Trip "${trip.name}" ended.')),
    );
  }

  Future<void> _openCurrencySheet() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  child: Text(
                    'Select Currency & Number Format',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: CurrencyFormatter.supportedCurrencies.length,
                    itemBuilder: (context, index) {
                      final item = CurrencyFormatter.supportedCurrencies[index];
                      final bool isSelected = item.code == _currencyCode;
                      final String sample = CurrencyFormatter.format(123456.78, item.code);

                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isSelected ? Colors.teal : Colors.grey.shade200,
                          foregroundColor: isSelected ? Colors.white : Colors.black87,
                          child: Text(
                            item.symbol.trim(),
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                        ),
                        title: Text('${item.code} - ${item.name}'),
                        subtitle: Text('Format preview: $sample'),
                        trailing: isSelected
                            ? const Icon(Icons.check_circle, color: Colors.teal)
                            : null,
                        onTap: () async {
                          await DBHelper.saveCurrency(item.code);
                          if (!mounted) return;
                          setState(() => _currencyCode = item.code);
                          Navigator.pop(sheetContext);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openReportSettingsSheet() async {
    bool enabled = _reportSettings.enabled;
    String frequency = _reportSettings.frequency;
    TimeOfDay selectedTime = TimeOfDay(
      hour: _reportSettings.hour,
      minute: _reportSettings.minute,
    );

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Scheduled Expense Report',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      Switch(
                        value: enabled,
                        onChanged: (val) => setSheetState(() => enabled = val),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Report Frequency',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'daily', label: Text('Daily')),
                        ButtonSegment(value: 'weekly', label: Text('Weekly')),
                        ButtonSegment(value: 'monthly', label: Text('Monthly')),
                      ],
                      selected: {frequency},
                      onSelectionChanged: enabled
                          ? (Set<String> newSelection) {
                              setSheetState(() => frequency = newSelection.first);
                            }
                          : null,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Notification Time',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: enabled
                        ? () async {
                            final TimeOfDay? picked = await showTimePicker(
                              context: context,
                              initialTime: selectedTime,
                            );
                            if (picked != null) {
                              setSheetState(() => selectedTime = picked);
                            }
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(12),
                        color: enabled ? null : Colors.grey.shade100,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.access_time, color: enabled ? Colors.teal : Colors.grey),
                              const SizedBox(width: 12),
                              Text(
                                selectedTime.format(context),
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: enabled ? Colors.black87 : Colors.grey,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            'Change',
                            style: TextStyle(
                              color: enabled ? Colors.teal : Colors.grey,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        if (enabled) {
                          await Permission.notification.request();
                          await Permission.scheduleExactAlarm.request();
                        }

                        final updated = ReportSettings(
                          enabled: enabled,
                          frequency: frequency,
                          hour: selectedTime.hour,
                          minute: selectedTime.minute,
                        );

                        await DBHelper.saveReportSettings(updated);
                        await ReportScheduler.applySchedule(updated);

                        if (!mounted) return;
                        setState(() => _reportSettings = updated);
                        Navigator.pop(sheetContext);

                        final String label = frequency[0].toUpperCase() + frequency.substring(1);
                        final String msg = enabled
                            ? '$label report scheduled for ${selectedTime.format(context)}'
                            : 'Scheduled reports turned off';
                        ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(msg)));
                      },
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('Save Schedule', style: TextStyle(fontSize: 16)),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSummary(bool isMonthly) {
    final Map<String, double> spentMap = {};
    final Map<String, double> investedMap = {};
    final Map<String, double> creditedMap = {};
    final Map<String, Map<String, double>> categoryMap = {};

    for (var e in _expenses) {
      if (e.isDuplicate == 1) continue;

      final String key = isMonthly ? e.month : e.date;
      if (e.type == 'credit') {
        creditedMap[key] = (creditedMap[key] ?? 0) + e.amount;
      } else if (e.isInvestment == 1) {
        investedMap[key] = (investedMap[key] ?? 0) + e.amount;
      } else {
        spentMap[key] = (spentMap[key] ?? 0) + e.amount;
        final String cat = e.displayCategory;
        final catTotals = categoryMap.putIfAbsent(key, () => <String, double>{});
        catTotals[cat] = (catTotals[cat] ?? 0) + e.amount;
      }
    }

    final List<String> keys = spentMap.keys
        .toSet()
        .union(investedMap.keys.toSet())
        .union(creditedMap.keys.toSet())
        .toList()
      ..sort((a, b) => b.compareTo(a));

    if (keys.isEmpty) {
      return Center(
        child: Text(_isSyncing ? "Scanning SMS messages..." : "No transactions recorded."),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: keys.length,
      itemBuilder: (context, index) {
        final String key = keys[index];
        final double spent = spentMap[key] ?? 0;
        final double invested = investedMap[key] ?? 0;
        final double credited = creditedMap[key] ?? 0;
        final catEntries = (categoryMap[key]?.entries.toList() ?? [])
          ..sort((a, b) => b.value.compareTo(a.value));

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
                    currencyCode: _currencyCode,
                  ),
                ),
              ).then((_) => _reloadFromDb());
            },
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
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
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey.shade600,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  Text(
                                    CurrencyFormatter.format(spent, _currencyCode, decimals: 0),
                                    style: const TextStyle(
                                      fontSize: 21,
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
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey.shade600,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  Text(
                                    CurrencyFormatter.format(invested, _currencyCode, decimals: 0),
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.green,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (catEntries.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: catEntries.map((entry) {
                              final color = CategoryUtils.colorFor(entry.key);
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: color.withOpacity(0.11),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${entry.key}: ${CurrencyFormatter.format(entry.value, _currencyCode, decimals: 0)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: color,
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                        if (credited > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Credited: + ${CurrencyFormatter.format(credited, _currencyCode, decimals: 0)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.teal.shade700,
                              fontWeight: FontWeight.w500,
                            ),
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
      return Center(
        child: Text(_isSyncing ? "Scanning SMS messages..." : "No transactions recorded."),
      );
    }

    final Trip? activeTrip = _activeTrip;
    final Set<int> activeExcluded =
        activeTrip?.id != null ? (_tripExclusions[activeTrip!.id!] ?? <int>{}) : <int>{};

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: _expenses.length,
      itemBuilder: (context, index) {
        final item = _expenses[index];
        final bool inActiveTrip =
            activeTrip != null && activeTrip.id != null && item.id != null && activeTrip.containsDate(item.date);
        final bool isExcluded = inActiveTrip && activeExcluded.contains(item.id!);

        return ExpandableTransactionCard(
          expense: item,
          currencyCode: _currencyCode,
          onToggleInvestment: () async {
            await DBHelper.toggleInvestment(item.id!, item.isInvestment);
            _reloadFromDb();
          },
          onToggleDuplicate: () async {
            await DBHelper.toggleDuplicate(item.id!, item.isDuplicate);
            _reloadFromDb();
          },
          showTripToggle: inActiveTrip,
          tripName: activeTrip?.name,
          isExcludedFromTrip: isExcluded,
          onToggleTripExclusion: inActiveTrip
              ? () async {
                  await DBHelper.toggleTripExclusion(activeTrip.id!, item.id!, isExcluded);
                  _reloadFromDb();
                }
              : null,
        );
      },
    );
  }

  Widget _buildTripSummaryCard(Trip trip, {required bool isActiveCard}) {
    final Set<int> excludedIds = trip.id != null ? (_tripExclusions[trip.id!] ?? <int>{}) : <int>{};
    double spent = 0;
    double invested = 0;
    int excludedCount = 0;
    final Map<String, double> catTotals = {};

    for (final e in _expenses) {
      if (!trip.containsDate(e.date) || e.isDuplicate == 1) continue;
      if (e.id != null && excludedIds.contains(e.id!)) {
        excludedCount++;
        continue;
      }
      if (e.type == 'debit') {
        if (e.isInvestment == 1) {
          invested += e.amount;
        } else {
          spent += e.amount;
          final String cat = e.displayCategory;
          catTotals[cat] = (catTotals[cat] ?? 0) + e.amount;
        }
      }
    }

    final catEntries = catTotals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final String dateLabel =
        trip.endDate != null ? '${trip.startDate} to ${trip.endDate}' : 'Started ${trip.startDate}';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: isActiveCard ? Colors.teal.shade50 : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TripDetailPage(
                initialTrip: trip,
                currencyCode: _currencyCode,
              ),
            ),
          ).then((_) => _reloadFromDb());
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                trip.name,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isActiveCard) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.teal,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'ACTIVE',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          dateLabel,
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: Colors.grey.shade500),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TRIP SPENT',
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.grey.shade700,
                            letterSpacing: 0.5,
                          ),
                        ),
                        Text(
                          CurrencyFormatter.format(spent, _currencyCode, decimals: 0),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: Colors.redAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (invested > 0)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'INVESTED',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.grey.shade700,
                              letterSpacing: 0.5,
                            ),
                          ),
                          Text(
                            CurrencyFormatter.format(invested, _currencyCode, decimals: 0),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              color: Colors.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (catEntries.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: catEntries.map((entry) {
                    final color = CategoryUtils.colorFor(entry.key);
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${entry.key}: ${CurrencyFormatter.format(entry.value, _currencyCode, decimals: 0)}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              if (excludedCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '$excludedCount transaction${excludedCount == 1 ? '' : 's'} excluded from trip',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
              if (isActiveCard) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _openEndTripDialog(trip),
                    icon: const Icon(Icons.flag_outlined, size: 18),
                    label: const Text('End Trip'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: const BorderSide(color: Colors.redAccent),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrips() {
    final Trip? activeTrip = _activeTrip;
    final List<Trip> pastTrips = _trips.where((t) => t.isActive == 0).toList();

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 10),
      children: [
        if (activeTrip != null)
          _buildTripSummaryCard(activeTrip, isActiveCard: true)
        else
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'No active trip',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Start a trip to group all spends during your travel dates and exclude unrelated bills.',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _openStartTripDialog,
                      icon: const Icon(Icons.flight_takeoff),
                      label: const Text('Start a Trip'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (pastTrips.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'PAST TRIPS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.7,
                color: Colors.grey.shade600,
              ),
            ),
          ),
          ...pastTrips.map((t) => _buildTripSummaryCard(t, isActiveCard: false)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Offline expense tracker'),
        actions: [
          if (_isSyncing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          TextButton.icon(
            onPressed: _openCurrencySheet,
            icon: const Icon(Icons.currency_exchange, size: 18),
            label: Text(
              _currencyCode,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: Icon(
              _reportSettings.enabled ? Icons.notifications_active : Icons.notifications_none,
              color: _reportSettings.enabled ? Colors.teal : null,
            ),
            tooltip: 'Report Schedule Settings',
            onPressed: _openReportSettingsSheet,
          ),
        ],
      ),
      body: _currentIndex == 0
          ? _buildSummary(false)
          : _currentIndex == 1
              ? _buildSummary(true)
              : _currentIndex == 2
                  ? _buildTransactions()
                  : _buildTrips(),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _currentIndex,
        onTap: (i) => setState(() => _currentIndex = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.calendar_today), label: 'Daily'),
          BottomNavigationBarItem(icon: Icon(Icons.calendar_month), label: 'Monthly'),
          BottomNavigationBarItem(icon: Icon(Icons.list), label: 'Transactions'),
          BottomNavigationBarItem(icon: Icon(Icons.luggage), label: 'Trips'),
        ],
      ),
    );
  }
}

class _StartTripDialog extends StatefulWidget {
  const _StartTripDialog();

  @override
  State<_StartTripDialog> createState() => _StartTripDialogState();
}

class _StartTripDialogState extends State<_StartTripDialog> {
  final TextEditingController _nameController = TextEditingController();
  DateTime _startDate = DateTime.now();
  String? _errorText;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String startStr = formatIsoDate(_startDate);
    return AlertDialog(
      title: const Text('Start a Trip'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Trip name',
              hintText: 'e.g. Weekend getaway',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_errorText != null) setState(() => _errorText = null);
            },
          ),
          const SizedBox(height: 14),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              final DateTime now = DateTime.now();
              final DateTime first = DateTime(2020);
              final DateTime last = now.add(const Duration(days: 365));
              final DateTime initial = _startDate.isBefore(first)
                  ? first
                  : (_startDate.isAfter(last) ? last : _startDate);
              final DateTime? picked = await showDatePicker(
                context: context,
                initialDate: initial,
                firstDate: first,
                lastDate: last,
              );
              if (picked != null) setState(() => _startDate = picked);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade400),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today, size: 18, color: Colors.teal),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Start date',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                        Text(
                          startStr,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    'Change',
                    style: TextStyle(fontSize: 13, color: Colors.teal.shade700),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final String name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _errorText = 'Please enter a trip name');
              return;
            }
            Navigator.pop(context, {'name': name, 'startDate': startStr});
          },
          child: const Text('Start'),
        ),
      ],
    );
  }
}

class _EndTripDialog extends StatefulWidget {
  final Trip trip;

  const _EndTripDialog({required this.trip});

  @override
  State<_EndTripDialog> createState() => _EndTripDialogState();
}

class _EndTripDialogState extends State<_EndTripDialog> {
  late DateTime _firstDate;
  late DateTime _endDate;

  @override
  void initState() {
    super.initState();
    _firstDate = DateTime.tryParse(widget.trip.startDate) ?? DateTime(2020);
    final DateTime now = DateTime.now();
    _endDate = now.isBefore(_firstDate) ? _firstDate : now;
  }

  @override
  Widget build(BuildContext context) {
    final String endStr = formatIsoDate(_endDate);
    return AlertDialog(
      title: Text('End "${widget.trip.name}"?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Started on ${widget.trip.startDate}. Select the final day of this trip:',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 14),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              final DateTime last = DateTime.now().add(const Duration(days: 365));
              final DateTime safeLast = last.isBefore(_firstDate) ? _firstDate : last;
              final DateTime safeInitial = _endDate.isBefore(_firstDate)
                  ? _firstDate
                  : (_endDate.isAfter(safeLast) ? safeLast : _endDate);
              final DateTime? picked = await showDatePicker(
                context: context,
                initialDate: safeInitial,
                firstDate: _firstDate,
                lastDate: safeLast,
              );
              if (picked != null) setState(() => _endDate = picked);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade400),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today, size: 18, color: Colors.redAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'End date',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                        Text(
                          endStr,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    'Change',
                    style: TextStyle(fontSize: 13, color: Colors.teal.shade700),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, endStr),
          child: const Text('End Trip'),
        ),
      ],
    );
  }
}

class CategoryBreakdownCard extends StatelessWidget {
  final List<Expense> expenses;
  final String currencyCode;
  final String? selectedCategory;
  final ValueChanged<String?> onSelectCategory;
  final Set<int> excludedExpenseIds;
  final String heading;

  const CategoryBreakdownCard({
    super.key,
    required this.expenses,
    required this.currencyCode,
    required this.selectedCategory,
    required this.onSelectCategory,
    this.excludedExpenseIds = const <int>{},
    this.heading = 'Spend by Category',
  });

  @override
  Widget build(BuildContext context) {
    double totalSpent = 0;
    double totalInvested = 0;
    double totalCredited = 0;
    double excludedAmount = 0;
    int excludedCount = 0;
    final Map<String, double> categoryTotals = {};

    for (final e in expenses) {
      if (e.isDuplicate == 1) continue;
      if (e.id != null && excludedExpenseIds.contains(e.id!)) {
        excludedCount++;
        if (e.type == 'debit') excludedAmount += e.amount;
        continue;
      }
      if (e.type == 'credit') {
        totalCredited += e.amount;
      } else if (e.isInvestment == 1) {
        totalInvested += e.amount;
      } else {
        totalSpent += e.amount;
        final String cat = e.displayCategory;
        categoryTotals[cat] = (categoryTotals[cat] ?? 0) + e.amount;
      }
    }

    final catEntries = categoryTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Card(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                        CurrencyFormatter.format(totalSpent, currencyCode, decimals: 0),
                        style: const TextStyle(
                          fontSize: 21,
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
                        CurrencyFormatter.format(totalInvested, currencyCode, decimals: 0),
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                          color: Colors.green,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (totalCredited > 0 || excludedCount > 0) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (totalCredited > 0)
                    Text(
                      'Credited: + ${CurrencyFormatter.format(totalCredited, currencyCode, decimals: 0)}',
                      style: TextStyle(fontSize: 12, color: Colors.teal.shade700, fontWeight: FontWeight.w500),
                    ),
                  if (excludedCount > 0)
                    Text(
                      'Excluded: $excludedCount (${CurrencyFormatter.format(excludedAmount, currencyCode, decimals: 0)})',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                    ),
                ],
              ),
            ],
            if (catEntries.isNotEmpty) ...[
              const Divider(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    heading,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  if (selectedCategory != null)
                    InkWell(
                      onTap: () => onSelectCategory(null),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Text(
                          'Show all',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.teal.shade700,
                          ),
                        ),
                      ),
                    )
                  else
                    Text(
                      'Tap to filter',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              ...catEntries.map((entry) {
                final Color color = CategoryUtils.colorFor(entry.key);
                final double ratio = totalSpent > 0 ? entry.value / totalSpent : 0.0;
                final int pct = (ratio * 100).round();
                final bool isSelected = selectedCategory == entry.key;

                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onSelectCategory(isSelected ? null : entry.key),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: isSelected ? color.withOpacity(0.12) : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                entry.key,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(
                              '$pct%',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              CurrencyFormatter.format(entry.value, currencyCode, decimals: 0),
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: ratio,
                          minHeight: 5,
                          backgroundColor: color.withOpacity(0.14),
                          color: color,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

class FilteredTransactionsPage extends StatefulWidget {
  final String filterKey;
  final bool isMonthly;
  final String currencyCode;

  const FilteredTransactionsPage({
    super.key,
    required this.filterKey,
    required this.isMonthly,
    required this.currencyCode,
  });

  @override
  State<FilteredTransactionsPage> createState() => _FilteredTransactionsPageState();
}

class _FilteredTransactionsPageState extends State<FilteredTransactionsPage> {
  List<Expense> _filtered = [];
  Trip? _activeTrip;
  Set<int> _activeTripExcluded = <int>{};
  String? _selectedCategory;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadFiltered();
  }

  Future<void> _loadFiltered() async {
    final all = await DBHelper.getExpenses();
    final activeTrip = await DBHelper.getActiveTrip();
    final excluded = activeTrip?.id != null
        ? await DBHelper.getTripExcludedIds(activeTrip!.id!)
        : <int>{};

    if (!mounted) return;
    setState(() {
      _filtered = all
          .where((e) => (widget.isMonthly ? e.month : e.date) == widget.filterKey)
          .toList();
      _activeTrip = activeTrip;
      _activeTripExcluded = excluded;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<Expense> displayed = _selectedCategory == null
        ? _filtered
        : _filtered
            .where((e) => e.isDuplicate == 0 && e.type == 'debit' && e.isInvestment == 0 && e.displayCategory == _selectedCategory)
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.filterKey),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _filtered.isEmpty
              ? const Center(child: Text('No transactions found.'))
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: displayed.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return CategoryBreakdownCard(
                        expenses: _filtered,
                        currencyCode: widget.currencyCode,
                        selectedCategory: _selectedCategory,
                        onSelectCategory: (cat) => setState(() => _selectedCategory = cat),
                      );
                    }
                    final item = displayed[index - 1];
                    final Trip? activeTrip = _activeTrip;
                    final bool inActiveTrip = activeTrip != null &&
                        activeTrip.id != null &&
                        item.id != null &&
                        activeTrip.containsDate(item.date);
                    final bool isExcluded = inActiveTrip && _activeTripExcluded.contains(item.id!);

                    return ExpandableTransactionCard(
                      expense: item,
                      currencyCode: widget.currencyCode,
                      onToggleInvestment: () async {
                        await DBHelper.toggleInvestment(item.id!, item.isInvestment);
                        _loadFiltered();
                      },
                      onToggleDuplicate: () async {
                        await DBHelper.toggleDuplicate(item.id!, item.isDuplicate);
                        _loadFiltered();
                      },
                      showTripToggle: inActiveTrip,
                      tripName: activeTrip?.name,
                      isExcludedFromTrip: isExcluded,
                      onToggleTripExclusion: inActiveTrip
                          ? () async {
                              await DBHelper.toggleTripExclusion(
                                  activeTrip.id!, item.id!, isExcluded);
                              _loadFiltered();
                            }
                          : null,
                    );
                  },
                ),
    );
  }
}

class TripDetailPage extends StatefulWidget {
  final Trip initialTrip;
  final String currencyCode;

  const TripDetailPage({
    super.key,
    required this.initialTrip,
    required this.currencyCode,
  });

  @override
  State<TripDetailPage> createState() => _TripDetailPageState();
}

class _TripDetailPageState extends State<TripDetailPage> {
  late Trip _trip;
  List<Expense> _tripExpenses = [];
  Set<int> _excludedIds = <int>{};
  String? _selectedCategory;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _trip = widget.initialTrip;
    _loadTripData();
  }

  Future<void> _loadTripData() async {
    final all = await DBHelper.getExpenses();
    final excluded = _trip.id != null
        ? await DBHelper.getTripExcludedIds(_trip.id!)
        : <int>{};

    if (!mounted) return;
    setState(() {
      _tripExpenses = all.where((e) => _trip.containsDate(e.date)).toList();
      _excludedIds = excluded;
      _isLoading = false;
    });
  }

  Future<void> _endTrip() async {
    if (_trip.id == null) return;
    final String? endDate = await showDialog<String>(
      context: context,
      builder: (_) => _EndTripDialog(trip: _trip),
    );
    if (endDate == null) return;
    await DBHelper.endTrip(_trip.id!, endDate);
    if (!mounted) return;
    setState(() {
      _trip = Trip(
        id: _trip.id,
        name: _trip.name,
        startDate: _trip.startDate,
        endDate: endDate,
        isActive: 0,
      );
    });
    await _loadTripData();
  }

  Future<void> _deleteTrip() async {
    if (_trip.id == null) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "${_trip.name}"?'),
        content: const Text(
          'This removes the trip record and its exclusions. Your underlying transactions will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await DBHelper.deleteTrip(_trip.id!);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final List<Expense> displayed = _selectedCategory == null
        ? _tripExpenses
        : _tripExpenses
            .where((e) =>
                e.isDuplicate == 0 &&
                e.type == 'debit' &&
                e.isInvestment == 0 &&
                (e.id == null || !_excludedIds.contains(e.id!)) &&
                e.displayCategory == _selectedCategory)
            .toList();

    final String subtitle = _trip.endDate != null
        ? '${_trip.startDate} to ${_trip.endDate}'
        : 'Started ${_trip.startDate} (Active)';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_trip.name, style: const TextStyle(fontSize: 18)),
            Text(
              subtitle,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
          ],
        ),
        actions: [
          if (_trip.isActive == 1)
            TextButton.icon(
              onPressed: _endTrip,
              icon: const Icon(Icons.flag_outlined, size: 18, color: Colors.redAccent),
              label: const Text('End', style: TextStyle(color: Colors.redAccent)),
            ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete Trip',
            onPressed: _deleteTrip,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: displayed.isEmpty ? 2 : displayed.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return CategoryBreakdownCard(
                    expenses: _tripExpenses,
                    currencyCode: widget.currencyCode,
                    selectedCategory: _selectedCategory,
                    onSelectCategory: (cat) => setState(() => _selectedCategory = cat),
                    excludedExpenseIds: _excludedIds,
                    heading: 'Trip Spend by Category',
                  );
                }
                if (displayed.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        _tripExpenses.isEmpty
                            ? 'No transactions found in these trip dates yet.'
                            : 'No trip transactions in $_selectedCategory.',
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                    ),
                  );
                }
                final item = displayed[index - 1];
                final bool isExcluded = item.id != null && _excludedIds.contains(item.id!);

                return ExpandableTransactionCard(
                  expense: item,
                  currencyCode: widget.currencyCode,
                  onToggleInvestment: () async {
                    await DBHelper.toggleInvestment(item.id!, item.isInvestment);
                    _loadTripData();
                  },
                  onToggleDuplicate: () async {
                    await DBHelper.toggleDuplicate(item.id!, item.isDuplicate);
                    _loadTripData();
                  },
                  showTripToggle: _trip.id != null && item.id != null,
                  tripName: _trip.name,
                  isExcludedFromTrip: isExcluded,
                  dimWhenTripExcluded: true,
                  onToggleTripExclusion: (_trip.id != null && item.id != null)
                      ? () async {
                          await DBHelper.toggleTripExclusion(_trip.id!, item.id!, isExcluded);
                          _loadTripData();
                        }
                      : null,
                );
              },
            ),
    );
  }
}

class ExpandableTransactionCard extends StatefulWidget {
  final Expense expense;
  final String currencyCode;
  final VoidCallback onToggleInvestment;
  final VoidCallback onToggleDuplicate;
  final bool showTripToggle;
  final String? tripName;
  final bool isExcludedFromTrip;
  final bool dimWhenTripExcluded;
  final VoidCallback? onToggleTripExclusion;

  const ExpandableTransactionCard({
    super.key,
    required this.expense,
    required this.currencyCode,
    required this.onToggleInvestment,
    required this.onToggleDuplicate,
    this.showTripToggle = false,
    this.tripName,
    this.isExcludedFromTrip = false,
    this.dimWhenTripExcluded = false,
    this.onToggleTripExclusion,
  });

  @override
  State<ExpandableTransactionCard> createState() => _ExpandableTransactionCardState();
}

class _ExpandableTransactionCardState extends State<ExpandableTransactionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.expense;
    final bool isCredit = e.type == 'credit';
    final bool isDup = e.isDuplicate == 1;
    final bool dimCard = isDup || (widget.dimWhenTripExcluded && widget.isExcludedFromTrip);
    final Color amountColor =
        dimCard ? Colors.grey : (isCredit ? Colors.green.shade700 : Colors.redAccent);
    final String sign = isCredit ? '+' : '-';
    final Color catColor = dimCard ? Colors.grey : CategoryUtils.colorFor(e.displayCategory);
    final String formattedAmount = CurrencyFormatter.format(e.amount, widget.currencyCode);

    return Card(
      color: dimCard ? Colors.grey.shade200 : null,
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
                              '$sign $formattedAmount',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: amountColor,
                                decoration: dimCard ? TextDecoration.lineThrough : null,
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
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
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
                            Text(
                              e.date,
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                            ),
                            if (widget.showTripToggle && !isDup && widget.onToggleTripExclusion != null)
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: widget.onToggleTripExclusion,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: widget.isExcludedFromTrip
                                        ? Colors.grey.withOpacity(0.2)
                                        : Colors.teal.withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        widget.isExcludedFromTrip ? Icons.block : Icons.luggage,
                                        size: 11,
                                        color: widget.isExcludedFromTrip
                                            ? Colors.grey.shade800
                                            : Colors.teal.shade800,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        widget.isExcludedFromTrip ? 'Not in trip' : 'In trip',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: widget.isExcludedFromTrip
                                              ? Colors.grey.shade800
                                              : Colors.teal.shade800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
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
                              color: e.isInvestment == 1
                                  ? Colors.green.withOpacity(0.12)
                                  : Colors.grey.withOpacity(0.1),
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
                            color: isDup
                                ? Colors.orange.withOpacity(0.2)
                                : Colors.grey.withOpacity(0.1),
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
                    color: dimCard ? Colors.white70 : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    e.body,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ),
                if (widget.showTripToggle && !isDup && widget.onToggleTripExclusion != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: widget.onToggleTripExclusion,
                      icon: Icon(
                        widget.isExcludedFromTrip ? Icons.add_circle_outline : Icons.block,
                        size: 16,
                      ),
                      label: Text(
                        widget.isExcludedFromTrip
                            ? 'Include in ${widget.tripName ?? 'trip'}'
                            : 'Not part of ${widget.tripName ?? 'trip'}',
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}