import 'dart:convert';
import 'dart:async';

import 'package:app_io/auth/providers/auth_provider.dart' as app_provider;
import 'package:app_io/util/services/company_context_service.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/CustomWidgets/CustomTabBar/custom_tabBar.dart';
import 'package:app_io/util/utils.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class DashboardConfigurations extends StatefulWidget {
  const DashboardConfigurations({super.key});

  @override
  State<DashboardConfigurations> createState() =>
      _DashboardConfigurationsState();
}

class _DashboardConfigurationsState extends State<DashboardConfigurations> {
  static const String _metaStartConnectionUrl =
      'https://us-central1-app-io-1c16f.cloudfunctions.net/startMetaBusinessConnectionHttp';
  static const String _metaSyncAssetsUrl =
      'https://us-central1-app-io-1c16f.cloudfunctions.net/syncMetaAssetsForCompanyHttp';
  static const String _metaDisconnectUrl =
      'https://us-central1-app-io-1c16f.cloudfunctions.net/disconnectMetaIntegrationHttp';

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      _userDocSubscription;

  bool hasConfigurarDashAccess = false;
  bool isLoading = true;
  bool _hasShownPermissionRevokedDialog = false;
  bool _isBusy = false;
  bool _isCompanyAccount = false;

  String? _companyId;
  String _companyName = 'Empresa';
  Set<String> contasSelecionadas = {};
  Set<String> bmsSelecionadas = {};
  List<Map<String, dynamic>> contasDisponiveis = [];

  double _scrollOffset = 0.0;

  @override
  void initState() {
    super.initState();
    _determineUserDocumentAndListen();
  }

  @override
  void dispose() {
    _userDocSubscription?.cancel();
    super.dispose();
  }

  Future<void> _determineUserDocumentAndListen() async {
    setState(() {
      isLoading = true;
    });

    final authProvider =
        Provider.of<app_provider.AuthProvider>(context, listen: false);
    final user = authProvider.user;

    if (user == null) {
      setState(() {
        isLoading = false;
      });
      return;
    }

    try {
      final companyContext =
          await CompanyContextService.resolveCurrentCompany(user);

      _companyId = companyContext.companyId;
      _companyName =
          companyContext.companyDoc.data()?['NomeEmpresa']?.toString() ??
              'Empresa';
      _isCompanyAccount = companyContext.isCompanyAccount;

      if (!_isCompanyAccount) {
        setState(() {
          isLoading = false;
        });
        _showRestrictedAccessAndExit(
          title: 'Acesso Restrito',
          message:
              'A integração da Meta pode ser configurada apenas pela conta principal da empresa.',
        );
        return;
      }

      _listenToUserDocument('empresas', _companyId!);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
      });
      showErrorDialog(
        context,
        'Não foi possível carregar a integração da Meta. Tente novamente em instantes.',
        'Erro',
      );
    }
  }

  void _listenToUserDocument(String collectionName, String userId) {
    _userDocSubscription = FirebaseFirestore.instance
        .collection(collectionName)
        .doc(userId)
        .snapshots()
        .listen((userDoc) async {
      final userData = userDoc.data();

      if (!mounted) return;

      setState(() {
        hasConfigurarDashAccess = userData?['configurarDash'] ?? false;
        _companyName = userData?['NomeEmpresa']?.toString() ?? _companyName;
        isLoading = false;
      });

      if (!hasConfigurarDashAccess) {
        if (_hasShownPermissionRevokedDialog) {
          return;
        }

        _hasShownPermissionRevokedDialog = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;

          await showModalBottomSheet(
            context: context,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: Theme.of(context).primaryColor),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20.0)),
            ),
            builder: (BuildContext context) {
              return Container(
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.background,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(20.0)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Permissão Revogada',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                    const SizedBox(height: 16.0),
                    Text(
                      'Você não tem mais permissão para acessar esta tela.',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 16,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24.0),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            Theme.of(context).colorScheme.primary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20.0),
                        ),
                      ),
                      child: Text(
                        'Ok',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 16,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );

          if (mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (context) => CustomTabBarPage()),
            );
          }
        });
      } else {
        _hasShownPermissionRevokedDialog = false;
        await _loadSelections();
      }
    });
  }

  Future<void> _showRestrictedAccessAndExit({
    required String title,
    required String message,
  }) async {
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).primaryColor),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20.0)),
      ),
      builder: (BuildContext context) {
        return Container(
          padding: const EdgeInsets.all(16.0),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.background,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(20.0)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
              const SizedBox(height: 16.0),
              Text(
                message,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 16,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24.0),
              ElevatedButton(
                onPressed: () {
                  Navigator.of(context).pop();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20.0),
                  ),
                ),
                child: Text(
                  'Ok',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 16,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (context) => CustomTabBarPage()),
    );
  }

  Future<void> _loadSelections() async {
    if (_companyId == null) {
      return;
    }

    try {
      final integrationDoc = await FirebaseFirestore.instance
          .collection('empresas')
          .doc(_companyId)
          .collection('integracoes')
          .doc('meta')
          .get();

      final contasSnapshot = await FirebaseFirestore.instance
          .collection('empresas')
          .doc(_companyId)
          .collection('integracoes')
          .doc('meta')
          .collection('contasAnuncio')
          .orderBy('name')
          .get();

      final integrationData = integrationDoc.data() ?? {};
      final isLegacyDemo = integrationData['provider'] == 'meta_demo' ||
          integrationData['demoMode'] == true;
      final selectedAccountIds = isLegacyDemo
          ? <String>[]
          : List<String>.from(integrationData['selectedAdAccountIds'] ?? []);
      final selectedBusinessIds = isLegacyDemo
          ? <String>[]
          : List<String>.from(integrationData['selectedBusinessIds'] ?? []);

      if (!mounted) return;

      setState(() {
        contasSelecionadas = selectedAccountIds.toSet();
        bmsSelecionadas = selectedBusinessIds.toSet();
        contasDisponiveis = isLegacyDemo
            ? []
            : contasSnapshot.docs.map((doc) {
          final data = doc.data();
          return {
            'id': doc.id,
            'name': data['name'] ?? 'Conta sem nome',
            'businessId': data['businessId']?.toString() ?? '',
            'businessName': data['businessName']?.toString() ?? 'Sem BM',
            'status': data['status']?.toString() ?? '',
            'currency': data['currency']?.toString() ?? '',
          };
        }).toList();
      });
    } catch (e) {
      if (!mounted) return;
      _showError('Erro ao carregar a integração da empresa: $e');
    }
  }

  Future<Map<String, dynamic>> _postMetaIntegrationRequest({
    required String url,
    required String actionName,
    required Map<String, dynamic> payload,
  }) async {
    debugPrint(
      '[Meta][DashboardConfig][$actionName] Enviando requisição: ${jsonEncode(payload)}',
    );

    final response = await http.post(
      Uri.parse(url),
      headers: const {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );

    debugPrint(
      '[Meta][DashboardConfig][$actionName] Status HTTP: ${response.statusCode}',
    );
    debugPrint(
      '[Meta][DashboardConfig][$actionName] Resposta: ${response.body}',
    );

    Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } catch (_) {
      throw Exception(
        'Resposta inválida do servidor ao executar "$actionName".',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data['message']?.toString() ??
            'Falha HTTP ${response.statusCode} ao executar "$actionName".',
      );
    }

    if (data['status']?.toString() != 'success') {
      throw Exception(
        data['message']?.toString() ??
            'Falha ao executar "$actionName" na integração Meta.',
      );
    }

    return data;
  }

  Future<void> _launchMetaConnect() async {
    if (_companyId == null) {
      _showError('A empresa atual não foi identificada.');
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) {
        throw Exception('Sua sessão expirou. Entre novamente no aplicativo.');
      }
      await firebaseUser.getIdToken(true);
      final result = await _postMetaIntegrationRequest(
        url: _metaStartConnectionUrl,
        actionName: 'startMetaBusinessConnection',
        payload: {
          'empresaId': _companyId,
          'requestedBy': firebaseUser.uid,
        },
      );
      final url = result['authorizationUrl']?.toString();

      if (url == null || url.isEmpty) {
        throw Exception('A URL de autorização da Meta não foi gerada.');
      }

      final launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );

      if (!launched) {
        throw Exception('Não foi possível abrir a autenticação da Meta.');
      }

      if (!mounted) return;
      _showSuccess(
        'A autenticação da Meta foi aberta. Após concluir o login, volte ao app e toque em "Atualizar conexão".',
      );
    } catch (e) {
      _showError('Erro ao iniciar conexão com a Meta: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _refreshMetaConnection() async {
    if (_companyId == null) {
      _showError('A empresa atual não foi identificada.');
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) {
        throw Exception('Sua sessão expirou. Entre novamente no aplicativo.');
      }
      await firebaseUser.getIdToken(true);
      await _postMetaIntegrationRequest(
        url: _metaSyncAssetsUrl,
        actionName: 'syncMetaAssetsForCompany',
        payload: {
          'empresaId': _companyId,
          'requestedBy': firebaseUser.uid,
        },
      );
      await _loadSelections();

      if (!mounted) return;
      _showSuccess('Ativos da Meta sincronizados com sucesso.');
    } catch (e) {
      _showError('Erro ao sincronizar ativos da Meta: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _disconnectMeta() async {
    if (_companyId == null) {
      _showError('A empresa atual não foi identificada.');
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) {
        throw Exception('Sua sessão expirou. Entre novamente no aplicativo.');
      }
      await firebaseUser.getIdToken(true);
      await _postMetaIntegrationRequest(
        url: _metaDisconnectUrl,
        actionName: 'disconnectMetaIntegration',
        payload: {
          'empresaId': _companyId,
          'requestedBy': firebaseUser.uid,
        },
      );
      await _loadSelections();

      if (!mounted) return;
      _showSuccess('Integração da Meta removida com sucesso.');
    } catch (e) {
      _showError('Erro ao desconectar a Meta: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _saveSelection() async {
    if (_companyId == null) {
      _showError('A empresa atual não foi identificada.');
      return;
    }

    if (contasSelecionadas.isEmpty) {
      _showAttention('Selecione ao menos uma conta de anúncio.');
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      final selectedAccounts = contasDisponiveis
          .where((item) => contasSelecionadas.contains(item['id']))
          .toList();

      final businessIds = selectedAccounts
          .map((item) => item['businessId']?.toString() ?? '')
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList();

      final accountNames = selectedAccounts
          .map((item) => item['name']?.toString() ?? '')
          .where((value) => value.isNotEmpty)
          .toList();

      await FirebaseFirestore.instance
          .collection('empresas')
          .doc(_companyId)
          .collection('integracoes')
          .doc('meta')
          .set({
        'selectedAdAccountIds': contasSelecionadas.toList(),
        'selectedAdAccountNames': accountNames,
        'selectedBusinessIds': businessIds,
        'dashboardConfiguredAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;
      _showSuccess('Contas da Meta salvas para o dashboard.');
    } catch (e) {
      _showError('Erro ao salvar as contas de anúncio: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  void _toggleConta(Map<String, dynamic> conta, bool? value) {
    final contaId = conta['id']?.toString();
    if (contaId == null || contaId.isEmpty) {
      return;
    }

    setState(() {
      if (value ?? false) {
        contasSelecionadas.add(contaId);
        final businessId = conta['businessId']?.toString() ?? '';
        if (businessId.isNotEmpty) {
          bmsSelecionadas.add(businessId);
        }
      } else {
        contasSelecionadas.remove(contaId);
      }
    });
  }

  void _showError(String message) {
    if (!mounted) return;

    final normalizedMessage = message
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(2)
        .join('\n');

    showErrorDialog(context, normalizedMessage, 'Erro');
  }

  void _showSuccess(String message) {
    if (!mounted) return;

    showErrorDialog(context, message, 'Sucesso');
  }

  void _showAttention(String message) {
    if (!mounted) return;

    showErrorDialog(context, message, 'Atenção');
  }

  @override
  Widget build(BuildContext context) {
    final appBarHeight = (120.0 - (_scrollOffset / 2)).clamp(96.0, 120.0);

    return ConnectivityBanner(
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: appBarHeight,
          automaticallyImplyLeading: false,
          flexibleSpace: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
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
                              Flexible(
                                child: Text(
                                  'Voltar',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 14,
                                    color:
                                        Theme.of(context).colorScheme.onSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      Text(
                        'Configurações de Dashboard',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSecondary,
                        ),
                      ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (_isBusy)
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  else
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.refresh,
                          color: Theme.of(context).colorScheme.onBackground,
                        ),
                        onPressed: _loadSelections,
                      ),
                    ),
                ],
              ),
            ),
          ),
          surfaceTintColor: Colors.transparent,
          backgroundColor: Theme.of(context).colorScheme.secondary,
        ),
        body: isLoading
            ? const Center(child: CircularProgressIndicator())
            : !hasConfigurarDashAccess
                ? const SizedBox.shrink()
                : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: _companyId == null
                        ? null
                        : FirebaseFirestore.instance
                            .collection('empresas')
                            .doc(_companyId)
                            .collection('integracoes')
                            .doc('meta')
                            .snapshots(),
                    builder: (context, snapshot) {
                      final integrationData = snapshot.data?.data() ?? {};
                      final isLegacyDemo =
                          integrationData['provider'] == 'meta_demo' ||
                              integrationData['demoMode'] == true;
                      final status = isLegacyDemo
                          ? 'nao_conectado'
                          : integrationData['status']?.toString() ??
                              'nao_conectado';
                      final connectedAt = integrationData['connectedAt'];
                      final lastSyncAt = integrationData['lastSyncAt'];
                      final selectedAccounts = isLegacyDemo
                          ? <String>[]
                          : List<String>.from(
                              integrationData['selectedAdAccountIds'] ?? [],
                            );

                      if (selectedAccounts.isNotEmpty &&
                          contasSelecionadas.isEmpty &&
                          contasDisponiveis.isNotEmpty) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          setState(() {
                            contasSelecionadas = selectedAccounts.toSet();
                          });
                        });
                      }

                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildCompanyCard(),
                            const SizedBox(height: 16),
                            _buildStatusCard(
                              status: status,
                              connectedAt: connectedAt,
                              lastSyncAt: lastSyncAt,
                              integrationData: integrationData,
                            ),
                            const SizedBox(height: 16),
                            _buildActionButtons(status),
                            const SizedBox(height: 16),
                            _buildContasCard(status),
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }

  Widget _buildCompanyCard() {
    return Card(
      color: Theme.of(context).colorScheme.secondary,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Empresa',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.background,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _companyName,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusCard({
    required String status,
    required dynamic connectedAt,
    required dynamic lastSyncAt,
    required Map<String, dynamic> integrationData,
  }) {
    final statusLabel = switch (status) {
      'connected' => 'Conectado',
      'error' => 'Com erro',
      _ => 'Não conectado',
    };

    final statusColor = switch (status) {
      'connected' => Theme.of(context).colorScheme.onTertiary,
      'error' => Theme.of(context).colorScheme.error,
      _ => Theme.of(context).colorScheme.inverseSurface,
    };

    return Card(
      color: Theme.of(context).colorScheme.secondary,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.account_tree_rounded, color: statusColor, size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Status da integração Meta',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _buildStatusRow('Status', statusLabel, statusColor),
            _buildStatusRow(
              'Usuário Meta',
              integrationData['metaUserName']?.toString() ?? 'Não identificado',
              Theme.of(context).colorScheme.onSecondary,
            ),
            _buildStatusRow(
              'Conectado em',
              _formatTimestamp(connectedAt),
              Theme.of(context).colorScheme.onSecondary,
            ),
            _buildStatusRow(
              'Última sincronização',
              _formatTimestamp(lastSyncAt),
              Theme.of(context).colorScheme.onSecondary,
            ),
            if ((integrationData['lastError']?.toString().isNotEmpty ?? false))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  integrationData['lastError'].toString(),
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusRow(String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RichText(
        text: TextSpan(
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: 14,
            color: Theme.of(context).colorScheme.onSecondary,
          ),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons(String status) {
    final canSync = status == 'connected' || status == 'error';

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        ElevatedButton.icon(
          onPressed: _isBusy ? null : _launchMetaConnect,
          icon: const Icon(Icons.login_rounded),
          label: const Text('Conectar Meta'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.tertiary,
            foregroundColor: Theme.of(context).colorScheme.outline,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(25),
            ),
          ),
        ),
        ElevatedButton.icon(
          onPressed: _isBusy || !canSync ? null : _refreshMetaConnection,
          icon: const Icon(Icons.sync_rounded),
          label: const Text('Atualizar conexão'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.primary,
            foregroundColor: Theme.of(context).colorScheme.outline,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(25),
            ),
          ),
        ),
        ElevatedButton.icon(
          onPressed:
              _isBusy || status == 'nao_conectado' ? null : _disconnectMeta,
          icon: const Icon(Icons.link_off_rounded),
          label: const Text('Desconectar'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.outline,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(25),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContasCard(String status) {
    final connected = status == 'connected';

    return Card(
      color: Theme.of(context).colorScheme.secondary,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.campaign_rounded,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Contas de anúncio do dashboard',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Selecione as contas que devem alimentar as métricas e os filtros do dashboard.',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: Theme.of(context).colorScheme.onSecondary.withOpacity(0.82),
              ),
            ),
            const SizedBox(height: 16),
            if (!connected)
              Text(
                'Conecte a Meta para carregar as contas desta empresa.',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.inverseSurface,
                ),
              )
            else if (contasDisponiveis.isEmpty)
              Text(
                'Nenhuma conta de anúncio sincronizada ainda.',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.inverseSurface,
                ),
              )
            else
              ...contasDisponiveis.map(
                (conta) => Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.background,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: CheckboxListTile(
                    value: contasSelecionadas.contains(conta['id']),
                    onChanged: _isBusy ? null : (value) => _toggleConta(conta, value),
                    activeColor: Theme.of(context).colorScheme.tertiary,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      conta['name']?.toString() ?? 'Conta sem nome',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                    subtitle: Text(
                      '${conta['businessName']}'
                      '${(conta['currency']?.toString().isNotEmpty ?? false) ? ' • ${conta['currency']}' : ''}',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context)
                            .colorScheme
                            .onSecondary
                            .withOpacity(0.75),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed: _isBusy || contasDisponiveis.isEmpty ? null : _saveSelection,
                icon: const Icon(Icons.save_rounded),
                label: const Text('Salvar contas'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.tertiary,
                  foregroundColor: Theme.of(context).colorScheme.outline,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTimestamp(dynamic value) {
    if (value is Timestamp) {
      return DateFormat('dd/MM/yyyy HH:mm').format(value.toDate());
    }
    return 'Não disponível';
  }
}
