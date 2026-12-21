import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../theme.dart';
import 'app_shell.dart';
import 'signup_screen.dart';

/// Replaces every screen with Log in (after a log out, or when the login ran out); logging in or signing up
/// replaces it with the app. Navigates from the login screen's own context: the one that called this is gone.
void goToLogin(BuildContext context) => Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (ctx) => LoginScreen(
          onLoginSuccess: () => Navigator.of(ctx)
              .pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AppShell()), (_) => false),
        ),
      ),
      (_) => false,
    );

class LoginScreen extends StatefulWidget {
  final Function() onLoginSuccess;

  const LoginScreen({Key? key, required this.onLoginSuccess}) : super(key: key);

  @override
  _LoginScreenState createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _apiService = ApiService();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    Widget feature(Color color, IconData icon, String label) => Expanded(
          child: Block(
            color: color,
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              IconRing(icon, size: 36),
              const SizedBox(height: 20),
              Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Container(
                    width: 48,
                    height: 48,
                    padding: const EdgeInsets.all(8),
                    decoration: const BoxDecoration(color: blockForest, shape: BoxShape.circle),
                    child: Image.asset('assets/piggy_white.png'),
                  ),
                  const SizedBox(width: 12),
                  const Text('Spendscape', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -.4)),
                ]),
                const SizedBox(height: 32),
                const PageTitle('Log in', under: 'See where your money went.'),
                const SizedBox(height: 24),
                Row(children: [
                  feature(blockLime, Icons.edit_note_rounded, 'Track'),
                  const SizedBox(width: 8),
                  feature(blockSalmon, Icons.call_split_rounded, 'Split'),
                  const SizedBox(width: 8),
                  feature(blockPeriwinkle, Icons.sms_outlined, 'Import'),
                ]),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _emailController,
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    prefixIcon: Icon(Icons.alternate_email_rounded),
                  ),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Enter your email';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _passwordController,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                  ),
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  onFieldSubmitted: (_) => _handleLogin(),
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Enter your password';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: _isLoading ? null : _handleLogin,
                  child: _isLoading
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Theme.of(context).colorScheme.surface))
                      : const Text('Log in'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _navigateToSignup,
                  child: const Text('Create an account'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleLogin() async {
    if (_formKey.currentState!.validate()) {
      setState(() => _isLoading = true);
      
      try {
        final success = await _apiService.login(
          _emailController.text,
          _passwordController.text,
        );

        if (success && mounted) {
          widget.onLoginSuccess();
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Invalid email or password')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not log in: ${'$e'.replaceFirst('Exception: ', '')}')),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  void _navigateToSignup() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SignupScreen(
          onSignupSuccess: widget.onLoginSuccess,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }
}