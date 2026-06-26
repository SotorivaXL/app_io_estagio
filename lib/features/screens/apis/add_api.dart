import 'dart:async';

import 'package:app_io/auth/providers/auth_provider.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class MetaAppSettingsPage extends StatefulWidget {
  const MetaAppSettingsPage({super.key});

  @override
  State<MetaAppSettingsPage> createState() => _MetaAppSettingsPageState();
}

class _MetaAppSettingsPageState extends State<MetaAppSettingsPage> {
  static const String _collection = 'integracoes';
  static const String _documentId = 'meta_app';

  final _formKey = GlobalKey<FormState>();
  final _appIdController = TextEditingController();
  final _appSecretController = TextEditingController();
  final _configIdController = TextEditingController();
  final _redirectUriController = TextEditingController();
  final _apiVersionController = TextEditingController(text: 'v22.0');
  final _scopesController = TextEditingController(
    text: 'ads_read,business_management',
  );

  bool _enabled = true;
  bool _isLoading = true;
  bool _isSaving = false;
  double _scrollOffset = 0.0;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      _permissionSubscription;
  bool _permissionRevokedShown = false;

  @override
  void initState() {
    super.initState();
    _subscribePermissionListener();
    _loadSettings();
  }

  @override
  void dispose() {
    _appIdController.dispose();
    _appSecretController.dispose();
    _configIdController.dispose();
    _redirectUriController.dispose();
    _apiVersionController.dispose();
    _scopesController.dispose();
    _permissionSubscription?.cancel();
    super.dispose();
  }

  void _subscribePermissionListener() {
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    if (user == null) return;

    final empresaDocRef =
        FirebaseFirestore.instance.collection('empresas').doc(user.uid);

    _permissionSubscription = empresaDocRef.snapshots().listen((docSnap) {
      final data = docSnap.data();
      if (data == null || (data['isDevAccount'] ?? false) == false) {
        if (_permissionRevokedShown) {
          return;
        }

        _permissionRevokedShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Permissão Revogada'),
              content: const Text(
                'Sua permissão para editar a configuração da Meta foi revogada.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Ok'),
                ),
              ],
            ),
          );

          if (mounted) {
            Navigator.of(context).pop();
          }
        });
      }
    });
  }

  Future<void> _loadSettings() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection(_collection)
          .doc(_documentId)
          .get();

      if (doc.exists) {
        final data = doc.data() ?? {};
        _appIdController.text = data['appId']?.toString() ?? '';
        _appSecretController.text = data['appSecret']?.toString() ?? '';
        _configIdController.text = data['configId']?.toString() ?? '';
        _redirectUriController.text = data['redirectUri']?.toString() ?? '';
        _apiVersionController.text = data['apiVersion']?.toString() ?? 'v22.0';

        final scopes = data['scopes'];
        if (scopes is List) {
          _scopesController.text = scopes.join(',');
        } else if (scopes is String && scopes.isNotEmpty) {
          _scopesController.text = scopes;
        }

        _enabled = data['enabled'] ?? true;
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao carregar configuração da Meta: $e'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveSettings() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final user = authProvider.user;

    setState(() {
      _isSaving = true;
    });

    try {
      final scopes = _scopesController.text
          .split(',')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();

      await FirebaseFirestore.instance
          .collection(_collection)
          .doc(_documentId)
          .set({
        'provider': 'meta',
        'appId': _appIdController.text.trim(),
        'appSecret': _appSecretController.text.trim(),
        'configId': _configIdController.text.trim(),
        'redirectUri': _redirectUriController.text.trim(),
        'apiVersion': _apiVersionController.text.trim(),
        'scopes': scopes,
        'enabled': _enabled,
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': user?.uid,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Configuração do App Meta salva com sucesso.',
            style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
          backgroundColor: Theme.of(context).colorScheme.tertiary,
        ),
      );

      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao salvar configuração da Meta: $e'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  InputDecoration _buildDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(
        fontFamily: 'Poppins',
        fontWeight: FontWeight.w500,
        fontSize: 14,
        color: Theme.of(context).colorScheme.onSecondary,
      ),
      filled: true,
      fillColor: Theme.of(context).colorScheme.secondary,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    bool obscureText = false,
    String? Function(String?)? validator,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: TextFormField(
        controller: controller,
        obscureText: obscureText,
        maxLines: maxLines,
        decoration: _buildDecoration(label),
        style: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.onSecondary,
        ),
        validator: validator,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appBarHeight = (100.0 - (_scrollOffset / 2)).clamp(0.0, 100.0);

    return ConnectivityBanner(
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: appBarHeight,
          automaticallyImplyLeading: false,
          flexibleSpace: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(context);
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.arrow_back_ios_new,
                              color: Theme.of(context).colorScheme.onBackground,
                              size: 18,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Voltar',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 14,
                                color:
                                    Theme.of(context).colorScheme.onSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Configurar App Meta',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSecondary,
                        ),
                      ),
                    ],
                  ),
                  _isSaving
                      ? const CircularProgressIndicator()
                      : IconButton(
                          icon: Icon(
                            Icons.save_alt_rounded,
                            color: Theme.of(context).colorScheme.onBackground,
                            size: 30,
                          ),
                          onPressed: _saveSettings,
                        ),
                ],
              ),
            ),
          ),
          surfaceTintColor: Colors.transparent,
          backgroundColor: Theme.of(context).colorScheme.secondary,
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                top: true,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Card(
                          color: Theme.of(context).colorScheme.secondary,
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Dados globais do App Meta',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Esses dados serão usados pelas Cloud Functions para iniciar a conexão da Meta por empresa.',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary
                                        .withOpacity(0.8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        _buildTextField(
                          controller: _appIdController,
                          label: 'App ID',
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Informe o App ID.';
                            }
                            return null;
                          },
                        ),
                        _buildTextField(
                          controller: _appSecretController,
                          label: 'App Secret',
                          obscureText: true,
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Informe o App Secret.';
                            }
                            return null;
                          },
                        ),
                        _buildTextField(
                          controller: _configIdController,
                          label: 'Config ID do Facebook Login for Business',
                        ),
                        _buildTextField(
                          controller: _redirectUriController,
                          label: 'URI de Redirecionamento',
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Informe a URI de redirecionamento.';
                            }

                            final uri = Uri.tryParse(value.trim());
                            if (uri == null || !uri.hasScheme) {
                              return 'Informe uma URI válida.';
                            }
                            return null;
                          },
                        ),
                        _buildTextField(
                          controller: _apiVersionController,
                          label: 'Versão da API',
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Informe a versão da API.';
                            }
                            return null;
                          },
                        ),
                        _buildTextField(
                          controller: _scopesController,
                          label: 'Permissões',
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Informe ao menos uma permissão.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          value: _enabled,
                          onChanged: (value) {
                            setState(() {
                              _enabled = value;
                            });
                          },
                          activeColor: Theme.of(context).colorScheme.tertiary,
                          tileColor: Theme.of(context).colorScheme.secondary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          title: Text(
                            'Ativar integração da Meta',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color:
                                  Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          subtitle: Text(
                            'Desative somente se quiser bloquear novas conexões temporariamente.',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSecondary
                                  .withOpacity(0.75),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
