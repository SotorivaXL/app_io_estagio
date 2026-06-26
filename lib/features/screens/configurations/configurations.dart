import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:app_io/auth/providers/auth_provider.dart' as appAuthProvider;
import 'package:app_io/util/services/company_context_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/utils.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({Key? key}) : super(key: key);

  @override
  _SettingsPageState createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const String _metaStartConnectionUrl =
      'https://us-central1-app-io-1c16f.cloudfunctions.net/startMetaBusinessConnectionHttp';
  static const String _metaDisconnectUrl =
      'https://us-central1-app-io-1c16f.cloudfunctions.net/disconnectMetaIntegrationHttp';

  String? userName;
  String? userEmail;
  Map<String, dynamic>? userData;
  String? cnpj;
  String? contract;
  String? role;
  bool notificationsEnabled = true;
  bool isDarkMode = false;
  bool _isLoading = false;
  bool _isCompanyAccount = false;
  bool _isMetaActionBusy = false;
  bool? copiarTelefones;
  String? _companyId;
  String _companyName = 'Empresa';

  List<QueryDocumentSnapshot<Map<String, dynamic>>> campaignDocs = [];

  @override
  void initState() {
    super.initState();
    _loadUserName();
    _loadCompanyContext();
    _listenToUserData();
    _loadPreferences();
    _getUserData(); // Carrega os dados do usuário inicialmente
  }

  Future<void> _loadUserName() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    setState(() {
      userName = prefs.getString('userName');
    });
  }

  Future<void> _getUserData() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user != null) {
      try {
        // Primeiro busca o documento na coleção 'users'
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();

        if (userDoc.exists) {
          userData = userDoc.data();
          userName = userData?['name'] ?? 'Nome não disponível';
          userEmail = user.email;
          role = userData?['role'] ?? 'Função não disponível';

          // Busca a permissão de 'copiarTelefones'
          copiarTelefones = userData?['copiarTelefones'] ?? false;
        } else {
          // Caso não encontre, busca na coleção 'empresas'
          final empresaDoc = await FirebaseFirestore.instance
              .collection('empresas')
              .doc(user.uid)
              .get();

          if (empresaDoc.exists) {
            userData = empresaDoc.data();
            userName = userData?['NomeEmpresa'] ?? 'Nome não disponível';
            userEmail = user.email;
            cnpj = userData?['cnpj'] ?? 'CNPJ não disponível';
            contract = userData?['contract'] ?? 'Contrato não disponível';

            // Busca a permissão de 'copiarTelefones'
            copiarTelefones = userData?['copiarTelefones'] ?? false;
          } else {
            showErrorDialog(context, 'Usuário não encontrado.', "Atenção");
            return;
          }
        }

        // Atualiza o nome do usuário no SharedPreferences
        SharedPreferences prefs = await SharedPreferences.getInstance();
        await prefs.setString('userName', userName ?? '');

        // Atualiza o estado da tela
        setState(() {});
      } catch (e) {
        showErrorDialog(context, 'Erro ao carregar os dados: $e', "Erro");
      }
    } else {
      showErrorDialog(context, 'Usuário não está autenticado.', "Atenção");
    }
  }

  Future<void> _loadCompanyContext() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    try {
      final companyContext = await CompanyContextService.resolveCurrentCompany(
        user,
      );

      if (!mounted) return;

      setState(() {
        _companyId = companyContext.companyId;
        _companyName =
            companyContext.companyDoc.data()?['NomeEmpresa']?.toString() ??
                'Empresa';
        _isCompanyAccount = companyContext.isCompanyAccount;
      });
    } catch (e) {
      debugPrint('Erro ao carregar contexto da empresa: $e');
    }
  }

  Future<Map<String, dynamic>> _postMetaIntegrationRequest({
    required String url,
    required String actionName,
    required Map<String, dynamic> payload,
  }) async {
    final response = await http.post(
      Uri.parse(url),
      headers: const {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );

    Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } catch (_) {
      throw Exception('Resposta inválida ao executar "$actionName".');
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
      _showMetaFeedback(
        title: 'Atenção',
        message: 'A empresa vinculada não foi identificada.',
      );
      return;
    }

    setState(() {
      _isMetaActionBusy = true;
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
      _showMetaFeedback(
        title: 'Sucesso',
        message:
            'A autenticação da Meta foi aberta. Depois de concluir o login, volte ao app para acompanhar o status da integração.',
      );
    } catch (e) {
      _showMetaFeedback(
        title: 'Erro',
        message: 'Erro ao iniciar conexão com a Meta: $e',
      );
    } finally {
      if (mounted) {
        setState(() {
          _isMetaActionBusy = false;
        });
      }
    }
  }

  Future<void> _disconnectMeta() async {
    if (_companyId == null) {
      _showMetaFeedback(
        title: 'Atenção',
        message: 'A empresa vinculada não foi identificada.',
      );
      return;
    }

    setState(() {
      _isMetaActionBusy = true;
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

      if (!mounted) return;
      _showMetaFeedback(
        title: 'Sucesso',
        message: 'Integração da Meta removida com sucesso.',
      );
    } catch (e) {
      _showMetaFeedback(
        title: 'Erro',
        message: 'Erro ao desconectar a Meta: $e',
      );
    } finally {
      if (mounted) {
        setState(() {
          _isMetaActionBusy = false;
        });
      }
    }
  }

  void _showMetaFeedback({
    required String title,
    required String message,
  }) {
    if (!mounted) return;
    showErrorDialog(context, message, title);
  }

  String _formatIntegrationTimestamp(dynamic value) {
    if (value is Timestamp) {
      return DateFormat('dd/MM/yyyy HH:mm').format(value.toDate());
    }
    return 'Não disponível';
  }

  Widget _buildMetaStatusRow({
    required String label,
    required String value,
    required Color color,
    required bool isDesktop,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RichText(
        text: TextSpan(
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: isDesktop ? 16 : 14,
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

  Widget _buildMetaIntegrationSection(bool isDesktop) {
    if (_companyId == null) {
      return const SizedBox.shrink();
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('empresas')
          .doc(_companyId)
          .collection('integracoes')
          .doc('meta')
          .snapshots(),
      builder: (context, snapshot) {
        final integrationData = snapshot.data?.data() ?? {};
        final isLegacyDemo = integrationData['provider'] == 'meta_demo' ||
            integrationData['demoMode'] == true;
        final status = isLegacyDemo
            ? 'nao_conectado'
            : integrationData['status']?.toString() ?? 'nao_conectado';
        final statusLabel = status == 'connected'
            ? 'Conectado'
            : status == 'error'
                ? 'Com erro'
                : 'Não conectado';
        final statusColor = status == 'connected'
            ? Theme.of(context).colorScheme.onTertiary
            : status == 'error'
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.inverseSurface;

        final lastError = integrationData['lastError']?.toString();

        return Card(
          color: Theme.of(context).colorScheme.secondary,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: EdgeInsets.all(isDesktop ? 24 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.account_tree_rounded,
                      color: statusColor,
                      size: isDesktop ? 30 : 24,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Integração Meta',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: isDesktop ? 22 : 18,
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _isCompanyAccount
                                ? 'Conecte ou desconecte a conta Meta usada pela empresa no dashboard.'
                                : 'Acompanhe abaixo o status atual da integração da empresa.',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: isDesktop ? 15 : 13,
                              fontWeight: FontWeight.w500,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSecondary
                                  .withOpacity(0.82),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _buildMetaStatusRow(
                  label: 'Empresa',
                  value: _companyName,
                  color: Theme.of(context).colorScheme.onSecondary,
                  isDesktop: isDesktop,
                ),
                _buildMetaStatusRow(
                  label: 'Status',
                  value: statusLabel,
                  color: statusColor,
                  isDesktop: isDesktop,
                ),
                _buildMetaStatusRow(
                  label: 'Usuário Meta',
                  value: integrationData['metaUserName']?.toString() ??
                      'Não identificado',
                  color: Theme.of(context).colorScheme.onSecondary,
                  isDesktop: isDesktop,
                ),
                _buildMetaStatusRow(
                  label: 'Conectado em',
                  value: _formatIntegrationTimestamp(
                    integrationData['connectedAt'],
                  ),
                  color: Theme.of(context).colorScheme.onSecondary,
                  isDesktop: isDesktop,
                ),
                _buildMetaStatusRow(
                  label: 'Última sincronização',
                  value: _formatIntegrationTimestamp(
                    integrationData['lastSyncAt'],
                  ),
                  color: Theme.of(context).colorScheme.onSecondary,
                  isDesktop: isDesktop,
                ),
                if (lastError != null && lastError.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      lastError,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: isDesktop ? 14 : 13,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 18),
                if (_isCompanyAccount)
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      ElevatedButton.icon(
                        onPressed:
                            _isMetaActionBusy ? null : _launchMetaConnect,
                        icon: const Icon(Icons.login_rounded),
                        label: Text(
                          status == 'connected'
                              ? 'Reconectar Meta'
                              : 'Conectar Meta',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.tertiary,
                          foregroundColor:
                              Theme.of(context).colorScheme.outline,
                          padding: EdgeInsets.symmetric(
                            horizontal: isDesktop ? 20 : 16,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(25),
                          ),
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _isMetaActionBusy || status == 'nao_conectado'
                            ? null
                            : _disconnectMeta,
                        icon: const Icon(Icons.link_off_rounded),
                        label: const Text('Desconectar'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.error,
                          foregroundColor:
                              Theme.of(context).colorScheme.outline,
                          padding: EdgeInsets.symmetric(
                            horizontal: isDesktop ? 20 : 16,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(25),
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    'Somente a conta principal da empresa pode conectar ou desconectar a integração.',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isDesktop ? 15 : 13,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context)
                          .colorScheme
                          .onSecondary
                          .withOpacity(0.78),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _listenToUserData() {
    final user = FirebaseAuth.instance.currentUser;

    if (user != null) {
      // Escuta as mudanças no documento do usuário na coleção 'users'
      FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots()
          .listen((userSnapshot) async {
        if (userSnapshot.exists) {
          final userData = userSnapshot.data();
          setState(() {
            userName = userData?['name'] ?? 'Nome não disponível';
            userEmail = user.email;
            role = userData?['role'] ?? 'Função não disponível';
            copiarTelefones = userData?['copiarTelefones'] ?? false;
          });
        } else {
          // Caso não esteja em 'users', escuta o documento na coleção 'empresas'
          FirebaseFirestore.instance
              .collection('empresas')
              .doc(user.uid)
              .snapshots()
              .listen((empresaSnapshot) {
            if (empresaSnapshot.exists) {
              final empresaData = empresaSnapshot.data();
              setState(() {
                userName = empresaData?['NomeEmpresa'] ?? 'Nome não disponível';
                userEmail = user.email;
                cnpj = empresaData?['cnpj'] ?? 'CNPJ não disponível';
                contract =
                    empresaData?['contract'] ?? 'Contrato não disponível';
                copiarTelefones = empresaData?['copiarTelefones'] ?? false;
              });
            } else {
              setState(() {
                copiarTelefones = false; // Revoga a permissão
              });
            }
          });
        }
      });
    }
  }

  Future<void> _loadPreferences() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    setState(() {
      notificationsEnabled = prefs.getBool('notificationsEnabled') ?? true;
      isDarkMode = prefs.getBool('isDarkMode') ?? false;
    });
  }

  Future<void> _updatePreferences() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool('notificationsEnabled', notificationsEnabled);
    await prefs.setBool('isDarkMode', isDarkMode);
  }

  void _showLogoutConfirmationDialog() {
    showModalBottomSheet(
      context: context,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).primaryColor, width: 2),
        borderRadius: BorderRadius.vertical(top: Radius.circular(25.0)),
      ),
      backgroundColor: Theme.of(context).colorScheme.background,
      builder: (BuildContext context) {
        return Container(
          padding: EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Confirmar Logout',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
              SizedBox(height: 10),
              Text(
                'Tem certeza que deseja sair?',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 16,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
              SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text('Cancelar',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.onSecondary)),
                  ),
                  SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: () async {
                      final authProvider =
                          Provider.of<appAuthProvider.AuthProvider>(context,
                              listen: false);
                      await authProvider.signOut();
                      Navigator.of(context).pushReplacementNamed('/login');
                    },
                    child: Text('Sair',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.outline)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildNotificationToggle(bool isDesktop) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            "Ativar/Desativar Notificações",
            style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: isDesktop ? 20 : 16, // Aumenta para desktop
              color: Theme.of(context).colorScheme.surfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        GestureDetector(
          onTap: () {
            setState(() {
              notificationsEnabled = !notificationsEnabled;
              _updatePreferences();
            });
          },
          child: AnimatedContainer(
            duration: Duration(milliseconds: 300),
            width: isDesktop ? 110 : 90,
            height: isDesktop ? 55 : 45,
            decoration: BoxDecoration(
              color: notificationsEnabled
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onPrimary,
              borderRadius: BorderRadius.circular(isDesktop ? 30 : 25),
              border: Border.all(
                  color: Theme.of(context).colorScheme.primary, width: 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black26,
                  offset: Offset(0, 4),
                  blurRadius: 5,
                ),
              ],
            ),
            child: Stack(
              children: [
                AnimatedAlign(
                  duration: Duration(milliseconds: 300),
                  alignment: notificationsEnabled
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8.0),
                    child: Icon(
                      notificationsEnabled
                          ? Icons.notifications
                          : Icons.notifications_off,
                      color: notificationsEnabled
                          ? Theme.of(context).colorScheme.outline
                          : Theme.of(context).colorScheme.primary,
                      size: isDesktop ? 32 : 25,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLogoutButton(bool isDesktop) {
    return Align(
      alignment: Alignment.center,
      child: ElevatedButton.icon(
        onPressed: _showLogoutConfirmationDialog,
        icon: Icon(
          Icons.exit_to_app,
          color: Theme.of(context).colorScheme.outline,
          size: isDesktop ? 30 : 24,
        ),
        label: Text(
          'Logout',
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: isDesktop ? 20 : 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
            color: Theme.of(context).colorScheme.outline,
          ),
        ),
        style: ElevatedButton.styleFrom(
          padding: EdgeInsetsDirectional.fromSTEB(
            isDesktop ? 35 : 30,
            isDesktop ? 20 : 15,
            isDesktop ? 35 : 30,
            isDesktop ? 20 : 15,
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(25),
          ),
          side: const BorderSide(
            color: Colors.transparent,
            width: 1,
          ),
        ),
      ),
    );
  }

  void _copyToClipboard(BuildContext context, String content) {
    Clipboard.setData(ClipboardData(text: content)).then((_) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Números de telefone copiados para a área de transferência!')),
      );
    }).catchError((e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Erro ao copiar para a área de transferência: $e')),
      );
    });
  }

  void _showCampaignsSheet(BuildContext context, bool isDesktop) async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      showErrorDialog(context, 'Usuário não autenticado.', 'Erro');
      return;
    }

    String? companyDocId;

    try {
      // Identifica o documento da empresa associado ao usuário
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (userDoc.exists) {
        final createdBy = userDoc.data()?['createdBy'];

        if (createdBy != null) {
          final companyDoc = await FirebaseFirestore.instance
              .collection('empresas')
              .doc(createdBy)
              .get();

          if (companyDoc.exists) {
            companyDocId = createdBy;
            final campaignsSnapshot =
                await companyDoc.reference.collection('campanhas').get();

            // Popula a variável campaignDocs
            setState(() {
              campaignDocs = campaignsSnapshot.docs;
            });
          }
        }
      } else {
        final companyDoc = await FirebaseFirestore.instance
            .collection('empresas')
            .doc(user.uid)
            .get();

        if (companyDoc.exists) {
          companyDocId = user.uid;
          final campaignsSnapshot =
              await companyDoc.reference.collection('campanhas').get();

          // Popula a variável campaignDocs
          setState(() {
            campaignDocs = campaignsSnapshot.docs;
          });
        }
      }

      if (campaignDocs.isEmpty) {
        showErrorDialog(context, 'Nenhuma campanha encontrada.', 'Atenção');
        return;
      }
    } catch (e) {
      showErrorDialog(context, 'Erro ao carregar campanhas: $e', 'Erro');
      return;
    }

    // Exibe o modal após carregar as campanhas
    showModalBottomSheet(
      backgroundColor: Theme.of(context).colorScheme.background,
      context: context,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.0)),
      ),
      builder: (context) {
        String? selectedCampaign;

        return StatefulBuilder(
          builder: (context, setState) {
            return Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Selecione uma Campanha',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isDesktop ? 24 : 20,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  SizedBox(height: isDesktop ? 20 : 16),
                  DropdownButton<String>(
                    isExpanded: true,
                    value: selectedCampaign,
                    hint: Text(
                      'Selecione',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: isDesktop ? 18 : 16,
                        fontWeight: FontWeight.w400,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                    items: campaignDocs.map((doc) {
                      return DropdownMenuItem<String>(
                        value: doc.id,
                        child: Text(
                          doc.data()['nome_campanha'] as String,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isDesktop ? 18 : 16,
                            fontWeight: FontWeight.w500,
                            color: Theme.of(context).colorScheme.onSecondary,
                          ),
                        ),
                      );
                    }).toList(),
                    onChanged: (value) {
                      SchedulerBinding.instance.addPostFrameCallback((_) {
                        setState(() {
                          selectedCampaign = value;
                        });
                      });
                    },
                    dropdownColor: Theme.of(context).colorScheme.background,
                  ),
                  SizedBox(height: isDesktop ? 30 : 20),
                  Center(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        elevation: 3,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(25),
                        ),
                        side: BorderSide(
                          color: Colors.transparent,
                          width: 1,
                        ),
                      ),
                      onPressed: selectedCampaign == null
                          ? null
                          : () async {
                              setState(() {
                                _isLoading = true;
                              });
                              try {
                                final selectedDoc = campaignDocs.firstWhere(
                                    (doc) => doc.id == selectedCampaign,
                                    orElse: () => throw Exception(
                                        'Documento não encontrado'));

                                final leadsSnapshot = await selectedDoc
                                    .reference
                                    .collection('leads')
                                    .get();

                                List<String> phones = leadsSnapshot.docs
                                    .map((doc) =>
                                        doc.data()['whatsapp'] as String?)
                                    .where((phone) => phone != null)
                                    .map((phone) => phone!
                                        .replaceAll(RegExp(r'\s|-|👦|👦'), '')
                                        .replaceAll(RegExp(r'^'), '55'))
                                    .toList();

                                if (phones.isEmpty) {
                                  showErrorDialog(
                                      context,
                                      'Nenhum número de telefone encontrado.',
                                      'Atenção');
                                  setState(() {
                                    _isLoading = false;
                                  });
                                  return;
                                }

                                final phonesContent = phones.join('\n');
                                _copyToClipboard(context, phonesContent);
                                Navigator.pop(context);
                              } catch (e) {
                                showErrorDialog(context,
                                    'Erro ao processar campanha: $e', 'Erro');
                              } finally {
                                setState(() {
                                  _isLoading = false;
                                });
                              }
                            },
                      child: _isLoading
                          ? SizedBox(
                              width: isDesktop ? 24 : 20,
                              height: isDesktop ? 24 : 20,
                              child: CircularProgressIndicator(
                                valueColor:
                                    AlwaysStoppedAnimation<Color>(Colors.white),
                                strokeWidth: 2.0,
                              ),
                            )
                          : Text(
                              'Copiar Telefones',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: isDesktop ? 20 : 18,
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context).colorScheme.outline,
                              ),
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

  @override
  Widget build(BuildContext context) {
    // Detecta se o dispositivo é desktop com base na largura da tela
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    return ConnectivityBanner(
      child: Scaffold(
        body: isDesktop
            ? Center(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: 1850, // Define a largura máxima para desktop
                  ),
                  padding: EdgeInsets.symmetric(horizontal: 50),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Avatar e Nome do Usuário
                        Center(
                          child: Column(
                            children: [
                              CircleAvatar(
                                radius: 65,
                                backgroundColor:
                                    Theme.of(context).colorScheme.primary,
                                child: Icon(
                                  Icons.camera_alt,
                                  color: Theme.of(context).colorScheme.outline,
                                  size: 50,
                                ),
                              ),
                              SizedBox(height: 30),
                              Text(
                                '$userName',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 28,
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceVariant,
                                ),
                              ),
                              SizedBox(height: 30),
                            ],
                          ),
                        ),

                        // Formulário com Labels Separadas
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Campo de Email
                            Text(
                              'Email',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color:
                                    Theme.of(context).colorScheme.onSecondary,
                              ),
                            ),
                            SizedBox(height: 12),
                            TextField(
                              readOnly: true,
                              enableInteractiveSelection: false,
                              controller: TextEditingController(
                                text: userEmail ?? 'Email não disponível',
                              ),
                              style: TextStyle(
                                fontSize: 18,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor:
                                    Theme.of(context).colorScheme.secondary,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                            SizedBox(height: 30),

                            // Campo de CNPJ (se existir)
                            if (cnpj != null) ...[
                              Text(
                                'CNPJ',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                              SizedBox(height: 12),
                              TextField(
                                readOnly: true,
                                enableInteractiveSelection: false,
                                controller: TextEditingController(
                                    text: cnpj ?? 'CNPJ não disponível'),
                                style: TextStyle(
                                  fontSize: 18,
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor:
                                      Theme.of(context).colorScheme.secondary,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                              SizedBox(height: 30),
                              Text(
                                'Final do Contrato',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                              SizedBox(height: 12),
                              TextField(
                                readOnly: true,
                                enableInteractiveSelection: false,
                                controller: TextEditingController(
                                    text:
                                        contract ?? 'Contrato não disponível'),
                                style: TextStyle(
                                  fontSize: 18,
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor:
                                      Theme.of(context).colorScheme.secondary,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                              SizedBox(height: 30),
                            ],

                            // Campo de Função (se existir)
                            if (role != null) ...[
                              Text(
                                'Função',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                              SizedBox(height: 12),
                              TextField(
                                readOnly: true,
                                enableInteractiveSelection: false,
                                controller: TextEditingController(
                                    text: role ?? 'Função não disponível'),
                                style: TextStyle(
                                  fontSize: 18,
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor:
                                      Theme.of(context).colorScheme.secondary,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                              SizedBox(height: 30),
                            ],
                            if (_companyId != null) ...[
                              _buildMetaIntegrationSection(isDesktop),
                              SizedBox(height: 40),
                            ],
                            SizedBox(height: 40),
                            _buildNotificationToggle(isDesktop),
                            SizedBox(height: 40),

                            if (copiarTelefones == true)
                              Align(
                                alignment: AlignmentDirectional.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Padding(
                                      padding: EdgeInsetsDirectional.fromSTEB(
                                          0, 0, 20, 0),
                                      child: _isLoading
                                          ? ElevatedButton(
                                              onPressed: null,
                                              style: ElevatedButton.styleFrom(
                                                padding: EdgeInsets.symmetric(
                                                  horizontal: 35,
                                                  vertical: 20,
                                                ),
                                                backgroundColor:
                                                    Theme.of(context)
                                                        .colorScheme
                                                        .primary,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(25),
                                                ),
                                              ),
                                              child: SizedBox(
                                                width: 24,
                                                height: 24,
                                                child:
                                                    CircularProgressIndicator(
                                                  valueColor:
                                                      AlwaysStoppedAnimation<
                                                          Color>(
                                                    Colors.white,
                                                  ),
                                                  strokeWidth: 2.0,
                                                ),
                                              ),
                                            )
                                          : ElevatedButton.icon(
                                              onPressed: () =>
                                                  _showCampaignsSheet(
                                                      context, isDesktop),
                                              icon: Icon(
                                                Icons.copy_all,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .outline,
                                                size: 30,
                                              ),
                                              label: Text(
                                                'Copiar telefones',
                                                style: TextStyle(
                                                  fontFamily: 'Poppins',
                                                  fontSize: 20,
                                                  fontWeight: FontWeight.w600,
                                                  letterSpacing: 0,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .outline,
                                                ),
                                              ),
                                              style: ElevatedButton.styleFrom(
                                                padding: EdgeInsetsDirectional
                                                    .fromSTEB(35, 20, 35, 20),
                                                backgroundColor:
                                                    Theme.of(context)
                                                        .colorScheme
                                                        .primary,
                                                elevation: 3,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(25),
                                                ),
                                                side: BorderSide(
                                                  color: Colors.transparent,
                                                  width: 1,
                                                ),
                                              ),
                                            ),
                                    ),

                                  ],
                                ),
                              ),
                            SizedBox(height: 30),
                            _buildLogoutButton(true),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: userName == null
                      ? Center(child: CircularProgressIndicator())
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Avatar e Nome do Usuário
                            Center(
                              child: Column(
                                children: [
                                  CircleAvatar(
                                    radius: 55,
                                    backgroundColor:
                                        Theme.of(context).colorScheme.primary,
                                    child: Icon(
                                      Icons.camera_alt,
                                      color:
                                          Theme.of(context).colorScheme.outline,
                                      size: 40,
                                    ),
                                  ),
                                  SizedBox(height: 20),
                                  Text(
                                    '$userName',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 22,
                                      fontWeight: FontWeight.w600,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surfaceVariant,
                                    ),
                                  ),
                                  SizedBox(height: 20),
                                ],
                              ),
                            ),

                            // Formulário com Labels Separadas
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Campo de Email
                                Text(
                                  'Email',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary,
                                  ),
                                ),
                                SizedBox(height: 8),
                                TextField(
                                  readOnly: true,
                                  enableInteractiveSelection: false,
                                  controller: TextEditingController(
                                    text: userEmail ?? 'Email não disponível',
                                  ),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor:
                                        Theme.of(context).colorScheme.secondary,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),

                                SizedBox(height: 20),

                                // Campo de CNPJ (se existir)
                                if (cnpj != null) ...[
                                  Text(
                                    'CNPJ',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                  ),
                                  SizedBox(height: 8),
                                  TextField(
                                    readOnly: true,
                                    enableInteractiveSelection: false,
                                    controller: TextEditingController(
                                        text: cnpj ?? 'CNPJ não disponível'),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: Theme.of(context)
                                          .colorScheme
                                          .secondary,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: 20),
                                  Text(
                                    'Final do Contrato',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                  ),
                                  SizedBox(height: 8),
                                  TextField(
                                    readOnly: true,
                                    enableInteractiveSelection: false,
                                    controller: TextEditingController(
                                        text: contract ??
                                            'Contrato não disponível'),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: Theme.of(context)
                                          .colorScheme
                                          .secondary,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: 20),
                                ],

                                // Campo de Função (se existir)
                                if (role != null) ...[
                                  Text(
                                    'Função',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                  ),
                                  SizedBox(height: 8),
                                  TextField(
                                    readOnly: true,
                                    enableInteractiveSelection: false,
                                    controller: TextEditingController(
                                        text: role ?? 'Função não disponível'),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: Theme.of(context)
                                          .colorScheme
                                          .secondary,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: 20),
                                ],
                                if (_companyId != null) ...[
                                  _buildMetaIntegrationSection(false),
                                  SizedBox(height: 30),
                                ],
                                SizedBox(height: 30),
                                _buildNotificationToggle(false),
                                SizedBox(height: 30),
                                // Botão de copiar telefones
                                if (copiarTelefones == true)
                                  Align(
                                    alignment: AlignmentDirectional.center,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.max,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Padding(
                                          padding:
                                              EdgeInsetsDirectional.fromSTEB(
                                                  0, 20, 20, 0),
                                          child: _isLoading
                                              ? ElevatedButton(
                                                  onPressed: null,
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                    padding:
                                                        EdgeInsets.symmetric(
                                                            horizontal: 25,
                                                            vertical: 20),
                                                    backgroundColor:
                                                        Theme.of(context)
                                                            .colorScheme
                                                            .primary,
                                                    shape:
                                                        RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              25),
                                                    ),
                                                  ),
                                                  child: SizedBox(
                                                    width: 20,
                                                    height: 20,
                                                    child:
                                                        CircularProgressIndicator(
                                                      valueColor:
                                                          AlwaysStoppedAnimation<
                                                              Color>(
                                                        Colors.white,
                                                      ),
                                                      strokeWidth: 2.0,
                                                    ),
                                                  ),
                                                )
                                              : ElevatedButton.icon(
                                                  onPressed: () =>
                                                      _showCampaignsSheet(
                                                          context, false),
                                                  icon: Icon(
                                                    Icons.copy_all,
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .outline,
                                                    size: 25,
                                                  ),
                                                  label: Text(
                                                    'Copiar telefones',
                                                    style: TextStyle(
                                                      fontFamily: 'Poppins',
                                                      fontSize: 18,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      letterSpacing: 0,
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .outline,
                                                    ),
                                                  ),
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                    padding:
                                                        EdgeInsetsDirectional
                                                            .fromSTEB(
                                                                30, 15, 30, 15),
                                                    backgroundColor:
                                                        Theme.of(context)
                                                            .colorScheme
                                                            .primary,
                                                    elevation: 3,
                                                    shape:
                                                        RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              25),
                                                    ),
                                                    side: BorderSide(
                                                      color: Colors.transparent,
                                                      width: 1,
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ),
                                  ),
                                SizedBox(height: 30),
                                _buildLogoutButton(false),
                              ],
                            ),
                          ],
                        ),
                ),
              ),
      ),
    );
  }
}
