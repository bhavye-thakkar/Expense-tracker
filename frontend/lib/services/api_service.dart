import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';  // Fixed import
import '../models/expense.dart';
import '../models/group.dart';
import '../models/group_expense.dart';
import '../models/group_member.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  // Phone builds: flutter build apk --dart-define=API_URL=http://<your-PC-LAN-IP>:8000
  /// Response text as UTF-8. JSON is always UTF-8, but package:http falls back to Latin-1 when the
  /// server's Content-Type has no charset, which turned emoji and ₹ into "ð..." boxes.
  static String _text(http.Response r) => utf8.decode(r.bodyBytes, allowMalformed: true);

  /// Bumped after any expense is created or deleted; screens listen and reload.
  static final changes = ValueNotifier<int>(0);

  static const String baseUrl = String.fromEnvironment('API_URL', defaultValue: 'http://127.0.0.1:8000');
  String? _token;
  String? _tokenType;

  // Initialize with stored token
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString('auth_token');
    _tokenType = prefs.getString('token_type');
  }

  // Store token
  Future<void> _persistToken(String token, String tokenType) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_token', token);
    await prefs.setString('token_type', tokenType);
    _token = token;
    _tokenType = tokenType;
  }

  // Clear stored token
  Future<void> _clearToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('token_type');
    _token = null;
    _tokenType = null;
  }

  // Headers with authentication
  Map<String, String> get _headers {
    final headers = {'Content-Type': 'application/json'};
    if (_token != null && _tokenType != null) {
      headers['Authorization'] = '$_tokenType $_token';
    }
    return headers;
  }

  // Signup method
  Future<bool> signup({
    required String email,
    required String password,
    required String fullName,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/users/'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': email,
          'password': password,
          'full_name': fullName,
        }),
      );

      print('Signup response status: ${response.statusCode}');

      if (response.statusCode == 200) {
        return await login(email, password);
      } else {
        throw Exception('Signup failed: ${_text(response)}');
      }
    } catch (e) {
      print('Signup error: $e');
      throw Exception('Failed to create account: $e');
    }
  }

  // Login method
  Future<bool> login(String email, String password) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/token'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {
          'username': email,
          'password': password,
        },
      );

      print('Login response status: ${response.statusCode}');

      if (response.statusCode == 200) {
        final data = json.decode(_text(response));
        await _persistToken(data['access_token'], data['token_type']);
        return true;
      }
      return false;
    } catch (e) {
      print('Login error: $e');
      return false;
    }
  }

  // Logout method
  Future<void> logout() async {
    me = null;
    await _clearToken();
  }

  // Get all expenses
  Future<List<Expense>> getExpenses() async {
    try {
      if (_token == null) {
        throw Exception('Not authenticated');
      }

      // The API pages at 100 by default; the dashboard needs every expense.
      // ponytail: one big page, add real paging if a user ever passes ~10k expenses.
      final response = await http.get(
        Uri.parse('$baseUrl/expenses/?limit=10000'),
        headers: _headers,
      );

      print('Get expenses response status: ${response.statusCode}');
      print('Get expenses response body: ${_text(response)}');

      if (response.statusCode == 200) {
        List<dynamic> data = json.decode(_text(response));
        return data.map((json) => Expense.fromJson(json)).toList();
      } else if (response.statusCode == 401) {
        await _clearToken();
        throw Exception('Unauthorized. Please log in again.');
      } else {
        throw Exception('Failed to load expenses. Status: ${response.statusCode}');
      }
    } catch (e) {
      print('Get expenses error: $e');
      rethrow;
    }
  }

  // Create new expense
  Future<Expense> createExpense(Expense expense) async {
    try {
      if (_token == null) {
        throw Exception('Not authenticated');
      }

      print('Creating expense with data: ${jsonEncode(expense.toJson())}');
      
      final response = await http.post(
        Uri.parse('$baseUrl/expenses/'),
        headers: _headers,
        body: jsonEncode(expense.toJson()),
      );

      print('Create expense response status: ${response.statusCode}');
      print('Create expense response body: ${_text(response)}');

      if (response.statusCode == 200) {
        changes.value++;
        return Expense.fromJson(json.decode(_text(response)));
      } else if (response.statusCode == 401) {
        await _clearToken();
        throw Exception('Unauthorized. Please log in again.');
      } else {
        throw Exception('Failed to create expense. Status: ${response.statusCode}, Body: ${_text(response)}');
      }
    } catch (e) {
      print('Create expense error: $e');
      rethrow;
    }
  }

  // Delete expense
  Future<void> deleteExpense(int id) async {
    try {
      if (_token == null) {
        throw Exception('Not authenticated');
      }

      print('Deleting expense with ID: $id');
      
      final response = await http.delete(
        Uri.parse('$baseUrl/expenses/$id'),
        headers: _headers,
      );

      print('Delete expense response status: ${response.statusCode}');
      print('Delete expense response body: ${_text(response)}');

      if (response.statusCode == 200) {
        changes.value++;
        return;
      } else if (response.statusCode == 401) {
        await _clearToken();
        throw Exception('Unauthorized. Please log in again.');
      } else if (response.statusCode == 404) {
        throw Exception('Expense not found');
      } else {
        throw Exception('Failed to delete expense. Status: ${response.statusCode}');
      }
    } catch (e) {
      print('Delete expense error: $e');
      rethrow;
    }
  }

  // Update expense
  Future<Expense> updateExpense(int id, Expense expense) async {
    try {
      if (_token == null) {
        throw Exception('Not authenticated');
      }

      print('Updating expense with ID: $id');
      print('Update data: ${jsonEncode(expense.toJson())}');
      
      final response = await http.put(
        Uri.parse('$baseUrl/expenses/$id'),
        headers: _headers,
        body: jsonEncode(expense.toJson()),
      );

      print('Update expense response status: ${response.statusCode}');
      print('Update expense response body: ${_text(response)}');

      if (response.statusCode == 200) {
        return Expense.fromJson(json.decode(_text(response)));
      } else if (response.statusCode == 401) {
        await _clearToken();
        throw Exception('Unauthorized. Please log in again.');
      } else if (response.statusCode == 404) {
        throw Exception('Expense not found');
      } else {
        throw Exception('Failed to update expense. Status: ${response.statusCode}');
      }
    } catch (e) {
      print('Update expense error: $e');
      rethrow;
    }
  }

  // Get statistics
  Future<Map<String, dynamic>> getStatistics() async {
    try {
      if (_token == null) {
        throw Exception('Not authenticated');
      }

      final response = await http.get(
        Uri.parse('$baseUrl/statistics/by_category'),
        headers: _headers,
      );

      print('Get statistics response status: ${response.statusCode}');
      print('Get statistics response body: ${_text(response)}');

      if (response.statusCode == 200) {
        return json.decode(_text(response));
      } else if (response.statusCode == 401) {
        await _clearToken();
        throw Exception('Unauthorized. Please log in again.');
      } else {
        throw Exception('Failed to load statistics. Status: ${response.statusCode}');
      }
    } catch (e) {
      print('Get statistics error: $e');
      rethrow;
    }
  }

  // Check authentication status
  bool get isAuthenticated => _token != null;

  // Create a new group
  /// [kind]: 'split' (Splitwise-style) or 'track' (just add up what everyone spends).
  Future<Group> createGroup(String name, {String kind = 'split'}) async {
    final response = await http.post(
      Uri.parse('$baseUrl/groups/'),
      headers: _headers,
      body: jsonEncode({'name': name, 'kind': kind}),
    );

    if (response.statusCode == 200) {
      return Group.fromJson(jsonDecode(_text(response)));
    } else {
      throw Exception('Failed to create group: ${_text(response)}');
    }
  }

  // Join a group by ID
  Future<void> joinGroup(int groupId) async {
    final response = await http.post(
      Uri.parse('$baseUrl/groups/$groupId/join'),
      headers: _headers,
    );

    if (response.statusCode != 200) {
      throw Exception('Failed to join group: ${_text(response)}');
    }
  }

  // Get groups the user is a member of
  Future<List<Group>> getUserGroups() async {
    final response = await http.get(
      Uri.parse('$baseUrl/groups/'),
      headers: _headers,
    );

    if (response.statusCode == 200) {
      List<dynamic> data = jsonDecode(_text(response));
      return data.map((e) => Group.fromJson(e)).toList();
    } else {
      throw Exception('Failed to load groups: ${_text(response)}');
    }
  }

  // Search groups by name
  Future<List<Group>> searchGroups(String name) async {
    final response = await http.get(
      Uri.parse('$baseUrl/groups/search/?name=$name'),
      headers: _headers,
    );

    if (response.statusCode == 200) {
      List<dynamic> data = jsonDecode(_text(response));
      return data.map((e) => Group.fromJson(e)).toList();
    } else {
      throw Exception('Failed to search groups: ${_text(response)}');
    }
  }

  // Get expenses for a group
  Future<List<GroupExpense>> getGroupExpenses(int groupId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/groups/$groupId/expenses/'),
      headers: _headers,
    );

    if (response.statusCode == 200) {
      List<dynamic> data = jsonDecode(_text(response));
      return data.map((e) => GroupExpense.fromJson(e)).toList();
    } else {
      throw Exception('Failed to load group expenses: ${_text(response)}');
    }
  }

  // Create a group expense
  Future<GroupExpense> createGroupExpense(int groupId, GroupExpense expense) async {
    try {
      // Convert customSplits Map<int, double> to a Map<String, double>
      Map<String, dynamic>? customSplitsJson;
      if (expense.customSplits != null) {
        customSplitsJson = expense.customSplits!.map(
          (key, value) => MapEntry(key.toString(), value),
        );
      }

      final response = await http.post(
        Uri.parse('$baseUrl/groups/$groupId/expenses'),
        headers: _headers,
        body: jsonEncode({
          'date': expense.date.toIso8601String(),
          'category': expense.category,
          'amount': expense.amount,
          'description': expense.description,
          'split_type': expense.splitType,
          'custom_splits': customSplitsJson,
        }),
      );

      print('Create group expense response status: ${response.statusCode}');
      print('Create group expense response body: ${_text(response)}');

      if (response.statusCode == 200) {
        return GroupExpense.fromJson(jsonDecode(_text(response)));
      } else {
        throw Exception('Failed to create group expense: ${_text(response)}');
      }
    } catch (e) {
      print('Create group expense error: $e');
      rethrow;
    }
  }

  // Delete a group expense
  Future<void> deleteGroupExpense(int groupId, int expenseId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/groups/$groupId/expenses/$expenseId'),
      headers: _headers,
    );

    if (response.statusCode != 200) {
      throw Exception('Failed to delete group expense: ${_text(response)}');
    }
  }

  Future<List<GroupMember>> getGroupMembers(int groupId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/groups/$groupId/members/'),  // Note the trailing slash
        headers: _headers,
      );

      print('Get group members response status: ${response.statusCode}');
      print('Get group members response body: ${_text(response)}');

      if (response.statusCode == 200) {
        List<dynamic> data = jsonDecode(_text(response));
        return data.map((e) => GroupMember.fromJson(e)).toList();
      } else if (response.statusCode == 404) {
        // Return empty list instead of throwing error if group not found
        print('Group not found or no members');
        return [];
      } else {
        throw Exception('Failed to load group members: ${_text(response)}');
      }
    } catch (e) {
      print('Get group members error: $e');
      // Return empty list on error
      return [];
    }
  }

  // ---- profile ----
  Map<String, dynamic>? me; // cached GET /users/me

  Future<Map<String, dynamic>> getMe() async {
    final r = await http.get(Uri.parse('$baseUrl/users/me'), headers: _headers);
    if (r.statusCode != 200) throw Exception('Failed to load profile: ${_text(r)}');
    return me = jsonDecode(_text(r)) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateMe(String fullName) async {
    final r = await http.patch(Uri.parse('$baseUrl/users/me'),
        headers: _headers, body: jsonEncode({'full_name': fullName}));
    if (r.statusCode != 200) throw Exception('Failed to update profile: ${_text(r)}');
    return me = jsonDecode(_text(r)) as Map<String, dynamic>;
  }

  // ---- group members ----
  /// Deletes a group with all its expenses, for everyone. Only its maker can.
  Future<void> deleteGroup(int groupId) async {
    final r = await http.delete(Uri.parse('$baseUrl/groups/$groupId'), headers: _headers);
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'Could not delete the group'));
  }

  /// Renames a group and/or switches it between 'split' and 'track'. Only its maker can.
  Future<Group> updateGroup(int groupId, {required String name, required String kind}) async {
    final r = await http.patch(Uri.parse('$baseUrl/groups/$groupId'),
        headers: _headers, body: jsonEncode({'name': name, 'kind': kind}));
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'Could not save the group'));
    return Group.fromJson(jsonDecode(_text(r)));
  }

  /// Adds someone by their 6-digit Spendscape number, or by email.
  Future<GroupMember> addGroupMember(int groupId, String numberOrEmail) async {
    final who = numberOrEmail.replaceAll(' ', '');
    final r = await http.post(Uri.parse('$baseUrl/groups/$groupId/members'),
        headers: _headers,
        body: jsonEncode(RegExp(r'^\d{6}$').hasMatch(who) ? {'code': who} : {'email': numberOrEmail.trim()}));
    if (r.statusCode == 422) throw Exception('That is not a 6-digit Spendscape number or an email');
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'Could not add member'));
    return GroupMember.fromJson(jsonDecode(_text(r)));
  }

  /// Per member: id, full_name, email, paid, share, balance (paid - share).
  Future<List<Map<String, dynamic>>> getGroupSummary(int groupId) async {
    final r = await http.get(Uri.parse('$baseUrl/groups/$groupId/summary'), headers: _headers);
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'Could not load group summary'));
    return (jsonDecode(_text(r)) as List).cast<Map<String, dynamic>>();
  }

  // ---- Gemini (server keeps the API key) ----
  /// messages: [{'role': 'user'|'model', 'text': ...}]; [file] (a photo or PDF) goes with the last one.
  /// Returns the reply and, when the file is a bill or receipt, what it says was paid, as an expense to check and add.
  Future<({String reply, Expense? bill})> aiChat(List<Map<String, String>> messages,
      {({String mime, Uint8List bytes})? file}) async {
    final r = await http
        .post(Uri.parse('$baseUrl/ai/chat'),
            headers: _headers,
            body: jsonEncode({
              'messages': messages,
              if (file != null) 'attachment': {'mime_type': file.mime, 'data': base64Encode(file.bytes)},
            }))
        .timeout(Duration(seconds: file == null ? 60 : 120));
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'AI is taking a nap'));
    final j = jsonDecode(_text(r)) as Map<String, dynamic>;
    final e = j['expense'] as Map<String, dynamic>?;
    final now = DateTime.now(), billDay = DateTime.tryParse(e?['date'] ?? '');
    return (
      reply: j['reply'] as String,
      bill: e == null
          ? null
          : Expense(
              date: billDay == null || billDay.isAfter(now) ? now : billDay, // a misread future date isn't a schedule
              category: e['category'] as String,
              amount: (e['amount'] as num).toDouble(),
              description: e['merchant'] as String,
              paymentMethod: (e['payment_method'] as String?) ?? '',
            ),
    );
  }

  /// items: {id: text} -> {id: (category, confidence, fromGemini, item)}; item is Gemini's guess of
  /// what was bought ("Padika"), or null.
  Future<Map<String, ({String category, double confidence, bool fromGemini, String? item})>> categorize(
      Map<String, String> items) async {
    final r = await http
        .post(Uri.parse('$baseUrl/ai/categorize'),
            headers: _headers,
            body: jsonEncode({
              'items': [for (final e in items.entries) {'id': e.key, 'text': e.value}]
            }))
        .timeout(const Duration(seconds: 45));
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'Could not categorize'));
    final results = (jsonDecode(_text(r)) as Map<String, dynamic>)['results'] as Map<String, dynamic>;
    return results.map((id, v) => MapEntry(id, (
          category: v['category'] as String,
          confidence: (v['confidence'] as num).toDouble(),
          fromGemini: v['source'] == 'gemini',
          item: v['item'] as String?,
        )));
  }

  /// Today's fuel prices in [city]: {city, date, petrol, diesel (₹/L), cng (₹/kg)}; a price is null if not found.
  Future<Map<String, dynamic>> fuelPrices(String city) async {
    final r = await http
        .get(Uri.parse('$baseUrl/fuel').replace(queryParameters: {'city': city}), headers: _headers)
        .timeout(const Duration(seconds: 60));
    if (r.statusCode != 200) throw Exception(_detail(_text(r), 'Could not load fuel prices'));
    return jsonDecode(_text(r)) as Map<String, dynamic>;
  }

  static String _detail(String body, String fallback) {
    try {
      final d = jsonDecode(body)['detail'];
      if (d is String) return d;
    } catch (_) {}
    return fallback;
  }
}
