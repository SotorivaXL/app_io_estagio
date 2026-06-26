import 'dart:async';

import 'package:app_io/auth/providers/auth_provider.dart';
import 'package:app_io/features/screens/form/create_form.dart';
import 'package:app_io/features/screens/form/edit_form.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/CustomWidgets/CustomTabBar/custom_tabBar.dart';
import 'package:app_io/util/utils.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class ManageForms extends StatefulWidget {
  @override
  _ManageFormsState createState() => _ManageFormsState();
}

class _ManageFormsState extends State<ManageForms> {
  static const String _allCompaniesValue = '__all_companies__';
  static const String _allCampaignsValue = '__all_campaigns__';

  bool hasGerenciarFormAccess = false;
  bool isDevAccount = false;
  bool isLoading = true;
  bool _hasShownPermissionRevokedDialog = false;

  final ScrollController _scrollController = ScrollController();
  double _scrollOffset = 0.0;

  String? selectedEmpresaId;
  String? selectedEmpresaName;
  String? selectedCampaignId;
  String? selectedCampaignName;
  String? currentEmpresaId;
  String? currentEmpresaName;
  String? _campaignListenerEmpresaId;

  List<Map<String, dynamic>> empresas = [];
  List<Map<String, dynamic>> campanhas = [];
  List<Map<String, dynamic>> forms = [];

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      _userDocSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      _currentEmpresaDocSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _empresasSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _campanhasSubscription;

  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _formSubscriptions = {};
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _companyCampaignSubscriptions = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(() {
      setState(() {
        _scrollOffset = _scrollController.offset;
      });
    });
    _determineUserDocumentAndListen();
  }

  @override
  void dispose() {
    _userDocSubscription?.cancel();
    _currentEmpresaDocSubscription?.cancel();
    _empresasSubscription?.cancel();
    _campanhasSubscription?.cancel();
    _cancelFormSubscriptions();
    _cancelCompanyCampaignSubscriptions();
    _scrollController.dispose();
    super.dispose();
  }

  void _cancelFormSubscriptions() {
    for (final subscription in _formSubscriptions.values) {
      subscription.cancel();
    }
    _formSubscriptions.clear();
  }

  void _cancelCompanyCampaignSubscriptions() {
    for (final subscription in _companyCampaignSubscriptions.values) {
      subscription.cancel();
    }
    _companyCampaignSubscriptions.clear();
  }

  String _campaignSubscriptionKey(String empresaId, String campanhaId) {
    return '$empresaId|$campanhaId';
  }

  bool _isActiveRecord(Map<String, dynamic> data) {
    return data['isDeleted'] != true;
  }

  Future<void> _loadEmpresas() async {
    try {
      _empresasSubscription = FirebaseFirestore.instance
          .collection('empresas')
          .snapshots()
          .listen((snapshot) {
        final updatedEmpresas = snapshot.docs
            .where((doc) => _isActiveRecord(doc.data()))
            .map((doc) => {
                  'id': doc.id,
                  'NomeEmpresa': doc['NomeEmpresa'] ?? 'Nome não disponível',
                })
            .toList()
          ..sort((a, b) => (a['NomeEmpresa'] as String)
              .compareTo(b['NomeEmpresa'] as String));

        setState(() {
          empresas = updatedEmpresas;
        });

        _applyFormAccessScope();
      });
    } catch (e) {
      print('Erro ao carregar empresas: $e');
      showErrorDialog(context, 'Erro ao carregar empresas.', 'Erro');
    }
  }

  String? _findEmpresaName(String empresaId) {
    for (final empresa in empresas) {
      if (empresa['id'] == empresaId) {
        return empresa['NomeEmpresa'] as String?;
      }
    }
    return null;
  }

  void _applyFormAccessScope() {
    if (!mounted || !hasGerenciarFormAccess || currentEmpresaId == null) {
      return;
    }

    if (isDevAccount) {
      if (_empresasSubscription == null) {
        _loadEmpresas();
      }

      if (empresas.isEmpty) {
        setState(() {
          campanhas = [];
          forms = [];
        });
        return;
      }

      if (selectedEmpresaId == null) {
        _setupAllCompaniesFormsListeners();
        return;
      }

      final selectedEmpresaNameFromList = _findEmpresaName(selectedEmpresaId!);
      if (selectedEmpresaNameFromList == null) {
        setState(() {
          selectedEmpresaId = null;
          selectedEmpresaName = null;
          selectedCampaignId = null;
          selectedCampaignName = null;
          campanhas = [];
        });
        _setupAllCompaniesFormsListeners();
        return;
      }

      selectedEmpresaName = selectedEmpresaNameFromList;
      if (_campaignListenerEmpresaId != selectedEmpresaId) {
        _loadCampanhasListener(selectedEmpresaId!);
      }
      return;
    }

    final empresaName = _findEmpresaName(currentEmpresaId!) ??
        currentEmpresaName ??
        'Nome não disponível';
    final shouldReloadCompany = selectedEmpresaId != currentEmpresaId ||
        _campaignListenerEmpresaId != currentEmpresaId;

    _empresasSubscription?.cancel();
    _empresasSubscription = null;

    setState(() {
      selectedEmpresaId = currentEmpresaId;
      selectedEmpresaName = empresaName;
      empresas = [
        {
          'id': currentEmpresaId,
          'NomeEmpresa': empresaName,
        },
      ];
      if (shouldReloadCompany) {
        selectedCampaignId = null;
        selectedCampaignName = null;
        campanhas = [];
        forms = [];
      }
    });

    if (shouldReloadCompany) {
      _loadCampanhasListener(currentEmpresaId!);
    }
  }

  void _loadCampanhasListener(String empresaId) {
    _campaignListenerEmpresaId = empresaId;
    _campanhasSubscription?.cancel();
    _cancelCompanyCampaignSubscriptions();
    _cancelFormSubscriptions();

    _campanhasSubscription = FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .collection('campanhas')
        .snapshots()
        .listen((snapshot) {
      final updatedCampanhas = snapshot.docs
          .where((doc) => _isActiveRecord(doc.data()))
          .map((doc) => {
                'id': doc.id,
                'nome_campanha': doc['nome_campanha'] ?? 'Nome não disponível',
              })
          .toList()
        ..sort((a, b) => (a['nome_campanha'] as String)
            .compareTo(b['nome_campanha'] as String));

      final selectedCampaignStillExists = selectedCampaignId == null ||
          updatedCampanhas
              .any((campanha) => campanha['id'] == selectedCampaignId);
      String? updatedSelectedCampaignName = selectedCampaignName;

      if (selectedCampaignId != null) {
        for (final campanha in updatedCampanhas) {
          if (campanha['id'] == selectedCampaignId) {
            updatedSelectedCampaignName = campanha['nome_campanha'] as String;
            break;
          }
        }
      }

      setState(() {
        campanhas = updatedCampanhas;
        if (!selectedCampaignStillExists) {
          selectedCampaignId = null;
          selectedCampaignName = null;
        } else {
          selectedCampaignName = updatedSelectedCampaignName;
        }
      });

      if (selectedCampaignId == null) {
        _setupAllFormsListeners();
      } else {
        _setupSingleFormListener(selectedCampaignId!);
      }
    });
  }

  void _setupAllCompaniesFormsListeners() {
    if (!isDevAccount) {
      return;
    }

    _campaignListenerEmpresaId = null;
    _campanhasSubscription?.cancel();
    _cancelCompanyCampaignSubscriptions();
    _cancelFormSubscriptions();

    setState(() {
      campanhas = [];
      forms = [];
    });

    for (final empresa in empresas) {
      final empresaId = empresa['id'] as String;
      final empresaNome = empresa['NomeEmpresa'] as String;

      _companyCampaignSubscriptions[empresaId] = FirebaseFirestore.instance
          .collection('empresas')
          .doc(empresaId)
          .collection('campanhas')
          .snapshots()
          .listen((snapshot) {
        final activeCampaignIds = <String>{};

        for (final campanhaDoc in snapshot.docs) {
          if (!_isActiveRecord(campanhaDoc.data())) {
            continue;
          }

          final campanhaId = campanhaDoc.id;
          activeCampaignIds.add(campanhaId);

          _subscribeToCampaignForms(
            empresaId: empresaId,
            empresaNome: empresaNome,
            campanhaId: campanhaId,
            campanhaNome: campanhaDoc['nome_campanha'] ?? 'Nome não disponível',
          );
        }

        final keysToRemove = _formSubscriptions.keys
            .where((key) =>
                key.startsWith('$empresaId|') &&
                !activeCampaignIds.contains(key.split('|').last))
            .toList();

        for (final key in keysToRemove) {
          _formSubscriptions[key]?.cancel();
          _formSubscriptions.remove(key);

          final removedCampaignId = key.split('|').last;
          setState(() {
            forms.removeWhere((form) =>
                form['empresa_id'] == empresaId &&
                form['campanha_id'] == removedCampaignId);
          });
        }
      });
    }
  }

  void _setupAllFormsListeners() {
    if (selectedEmpresaId == null || selectedEmpresaName == null) {
      return;
    }

    _cancelFormSubscriptions();
    setState(() {
      forms = [];
    });

    for (final campanha in campanhas) {
      _subscribeToCampaignForms(
        empresaId: selectedEmpresaId!,
        empresaNome: selectedEmpresaName!,
        campanhaId: campanha['id'] as String,
        campanhaNome: campanha['nome_campanha'] as String,
      );
    }
  }

  void _setupSingleFormListener(String campanhaId) {
    if (selectedEmpresaId == null || selectedEmpresaName == null) {
      return;
    }

    _cancelFormSubscriptions();
    setState(() {
      forms = [];
    });

    _subscribeToCampaignForms(
      empresaId: selectedEmpresaId!,
      empresaNome: selectedEmpresaName!,
      campanhaId: campanhaId,
      campanhaNome: selectedCampaignName ?? 'Campanha desconhecida',
    );
  }

  void _subscribeToCampaignForms({
    required String empresaId,
    required String empresaNome,
    required String campanhaId,
    required String campanhaNome,
  }) {
    final key = _campaignSubscriptionKey(empresaId, campanhaId);

    if (_formSubscriptions.containsKey(key)) {
      setState(() {
        for (final form in forms) {
          if (form['empresa_id'] == empresaId &&
              form['campanha_id'] == campanhaId) {
            form['empresa_nome'] = empresaNome;
            form['campanha_nome'] = campanhaNome;
          }
        }
      });
      return;
    }

    _formSubscriptions[key] = FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .collection('campanhas')
        .doc(campanhaId)
        .collection('forms')
        .snapshots()
        .listen((snapshot) {
      final updatedForms = snapshot.docs
          .where((doc) => _isActiveRecord(doc.data()))
          .map((doc) => {
                'id': doc.id,
                'form_name': doc['form_name'] ?? 'Formulário sem nome',
                'campanha_id': campanhaId,
                'campanha_nome': campanhaNome,
                'empresa_id': empresaId,
                'empresa_nome': empresaNome,
              })
          .toList();

      setState(() {
        forms.removeWhere((form) =>
            form['empresa_id'] == empresaId &&
            form['campanha_id'] == campanhaId);
        forms.addAll(updatedForms);
      });
    });
  }

  Future<void> _determineUserDocumentAndListen() async {
    setState(() {
      isLoading = true;
    });

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final user = authProvider.user;

    if (user == null) {
      print("Usuário não está autenticado.");
      setState(() {
        isLoading = false;
      });
      return;
    }

    try {
      var userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (userDoc.exists) {
        final userData = userDoc.data();
        final createdBy = userData?['createdBy'] as String?;

        if (createdBy == null || createdBy.isEmpty) {
          print('Campo "createdBy" não encontrado no documento do usuário.');
          setState(() {
            isLoading = false;
          });
          return;
        }

        currentEmpresaId = createdBy;
        _listenToCurrentEmpresaDocument(createdBy);
        _listenToUserDocument('users', user.uid);
        return;
      }

      userDoc = await FirebaseFirestore.instance
          .collection('empresas')
          .doc(user.uid)
          .get();

      if (userDoc.exists) {
        currentEmpresaId = user.uid;
        currentEmpresaName = userDoc.data()?['NomeEmpresa'] as String?;
        _listenToUserDocument('empresas', user.uid);
        return;
      }

      print(
          "Documento do usuário não encontrado nas coleções 'empresas' ou 'users'.");
      setState(() {
        isLoading = false;
      });
    } catch (e) {
      print("Erro ao recuperar as permissões do usuário: $e");
      setState(() {
        isLoading = false;
      });
    }
  }

  void _listenToUserDocument(String collectionName, String userId) {
    _userDocSubscription = FirebaseFirestore.instance
        .collection(collectionName)
        .doc(userId)
        .snapshots()
        .listen((userDoc) {
      if (userDoc.exists) {
        _updatePermissions(
          userDoc,
          isCompanyDocument: collectionName == 'empresas',
        );
      } else {
        print(
            "Documento do usuário não encontrado na coleção '$collectionName'.");
      }
    });
  }

  void _listenToCurrentEmpresaDocument(String empresaId) {
    _currentEmpresaDocSubscription?.cancel();
    _currentEmpresaDocSubscription = FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .snapshots()
        .listen((empresaDoc) {
      if (!mounted || !empresaDoc.exists) {
        return;
      }

      final empresaData = empresaDoc.data();
      setState(() {
        currentEmpresaName = empresaData?['NomeEmpresa'] as String? ??
            _findEmpresaName(empresaId) ??
            'Nome não disponível';
        isDevAccount = empresaData?['isDevAccount'] ?? false;
      });

      _applyFormAccessScope();
    });
  }

  void _updatePermissions(
    DocumentSnapshot<Map<String, dynamic>> userDoc, {
    required bool isCompanyDocument,
  }) {
    final userData = userDoc.data();

    if (!mounted) return;

    setState(() {
      hasGerenciarFormAccess = userData?['criarForm'] ?? false;
      if (isCompanyDocument) {
        currentEmpresaId = userDoc.id;
        currentEmpresaName = userData?['NomeEmpresa'] as String? ??
            _findEmpresaName(userDoc.id) ??
            'Nome não disponível';
        isDevAccount = userData?['isDevAccount'] ?? false;
      } else {
        currentEmpresaId =
            userData?['createdBy'] as String? ?? currentEmpresaId;
      }
      isLoading = false;
    });
    if (!hasGerenciarFormAccess) {
      _empresasSubscription?.cancel();
      _empresasSubscription = null;
      _campanhasSubscription?.cancel();
      _campanhasSubscription = null;
      _cancelCompanyCampaignSubscriptions();
      _cancelFormSubscriptions();
      setState(() {
        empresas = [];
        campanhas = [];
        forms = [];
        selectedEmpresaId = null;
        selectedEmpresaName = null;
        selectedCampaignId = null;
        selectedCampaignName = null;
        _campaignListenerEmpresaId = null;
      });

      if (_hasShownPermissionRevokedDialog) return;
      _hasShownPermissionRevokedDialog = true;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;

        await showModalBottomSheet(
          context: context,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: Theme.of(context).primaryColor),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20.0)),
          ),
          builder: (BuildContext context) {
            return Container(
              padding: EdgeInsets.all(16.0),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.background,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20.0)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Permissão revogada',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  SizedBox(height: 16.0),
                  Text(
                    'Você não tem mais permissão para acessar esta tela.',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 16,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: 24.0),
                  ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      padding:
                          EdgeInsets.symmetric(horizontal: 32, vertical: 12),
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
      _applyFormAccessScope();
    }
  }

  Future<void> copyFormCode(
      String empresaId, String campanhaId, String formId) async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('empresas')
          .doc(empresaId)
          .collection('campanhas')
          .doc(campanhaId)
          .collection('forms')
          .doc(formId)
          .get();

      if (!mounted) return;

      if (!doc.exists) {
        showErrorDialog(context, "Formulário não encontrado.", "Erro");
        return;
      }

      final formData = Map<String, dynamic>.from(doc.data()!);
      final formCode =
          (formData['html_form'] ?? formData['formHtml'])?.toString() ?? '';

      if (formCode.trim().isEmpty) {
        showErrorDialog(
          context,
          "Este formulário não possui código salvo para copiar.",
          "Erro",
        );
        return;
      }

      await Clipboard.setData(ClipboardData(text: formCode));
      if (!mounted) return;

      showErrorDialog(
        context,
        "Código do formulário copiado para a área de transferência!",
        "Sucesso",
      );
    } catch (e) {
      debugPrint('Erro ao copiar código do formulário: $e');
      if (!mounted) return;

      showErrorDialog(context, "Erro ao copiar código do formulário.", "Erro");
    }
  }

  Future<void> deleteForm(
      String empresaId, String campanhaId, String formId) async {
    try {
      final callable =
          FirebaseFunctions.instance.httpsCallable('softDeleteForm');
      final result = await callable.call(<String, dynamic>{
        'companyId': empresaId,
        'campaignId': campanhaId,
        'formId': formId,
      });
      final resultData = Map<String, dynamic>.from(result.data as Map);
      showErrorDialog(
        context,
        resultData['message']?.toString() ?? "Formulário excluído com sucesso!",
        "Sucesso",
      );
    } on FirebaseFunctionsException catch (e) {
      print(
          'Erro ao excluir formulário via Cloud Function: ${e.code} - ${e.message}');

      if (_shouldFallbackToFirestoreDelete(e)) {
        try {
          await _softDeleteFormDirectly(empresaId, campanhaId, formId);
          if (!mounted) return;
          showErrorDialog(
            context,
            "Formulário excluído com sucesso!",
            "Sucesso",
          );
          return;
        } catch (fallbackError) {
          print('Erro ao excluir formulário diretamente: $fallbackError');
        }
      }

      if (!mounted) return;
      showErrorDialog(
          context, e.message ?? "Erro ao excluir formulário.", "Erro");
    } catch (e) {
      print('Erro ao excluir formulário: $e');
      if (!mounted) return;
      showErrorDialog(context, "Erro ao excluir formulário.", "Erro");
    }
  }

  bool _shouldFallbackToFirestoreDelete(FirebaseFunctionsException error) {
    final message = (error.message ?? '').toLowerCase();
    return error.code == 'not-found' ||
        error.code == 'unimplemented' ||
        error.code == 'unavailable' ||
        message.contains('not_found') ||
        message.contains('not found') ||
        message.contains('function was not found');
  }

  Future<void> _softDeleteFormDirectly(
      String empresaId, String campanhaId, String formId) async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);

    await FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .collection('campanhas')
        .doc(campanhaId)
        .collection('forms')
        .doc(formId)
        .update({
      'isDeleted': true,
      'deletedAt': FieldValue.serverTimestamp(),
      'deletedByUid': authProvider.user?.uid ?? '',
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  void _showDeleteConfirmationDialog(
      String empresaId, String campanhaId, String formId) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Excluir Formulário'),
          content: Text('Tem certeza que deseja excluir este formulário?'),
          actions: [
            TextButton(
              child: Text(
                'Cancelar',
                style:
                    TextStyle(color: Theme.of(context).colorScheme.onSecondary),
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
            TextButton(
              child: Text(
                'Excluir',
                style: TextStyle(color: Colors.red),
              ),
              onPressed: () async {
                Navigator.of(context).pop();
                await deleteForm(empresaId, campanhaId, formId);
              },
            ),
          ],
        );
      },
    );
  }

  void _navigateWithBottomToTopTransition(BuildContext context, Widget page) {
    Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => page,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          const begin = Offset(0.0, 1.0);
          const end = Offset.zero;
          const curve = Curves.easeInOut;

          final tween =
              Tween(begin: begin, end: end).chain(CurveTween(curve: curve));
          final offsetAnimation = animation.drive(tween);

          return SlideTransition(
            position: offsetAnimation,
            child: child,
          );
        },
        transitionDuration: Duration(milliseconds: 300),
      ),
    );
  }

  List<Map<String, dynamic>> _sortedForms() {
    final sortedForms = List<Map<String, dynamic>>.from(forms);
    sortedForms.sort((a, b) {
      final empresaCompare =
          (a['empresa_nome'] as String).compareTo(b['empresa_nome'] as String);
      if (empresaCompare != 0) return empresaCompare;

      final campanhaCompare = (a['campanha_nome'] as String)
          .compareTo(b['campanha_nome'] as String);
      if (campanhaCompare != 0) return campanhaCompare;

      return (a['form_name'] as String).compareTo(b['form_name'] as String);
    });
    return sortedForms;
  }

  Widget _buildEmpresaFilter(bool isDesktop) {
    if (!isDevAccount) {
      return SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
      child: DropdownButtonFormField<String>(
        isExpanded: true,
        alignment: Alignment.center,
        value: selectedEmpresaId ?? _allCompaniesValue,
        onChanged: (val) {
          if (val == null) return;

          if (val == _allCompaniesValue) {
            setState(() {
              selectedEmpresaId = null;
              selectedEmpresaName = null;
              selectedCampaignId = null;
              selectedCampaignName = null;
              campanhas = [];
            });
            _setupAllCompaniesFormsListeners();
            return;
          }

          final empresa = empresas.firstWhere((item) => item['id'] == val);
          setState(() {
            selectedEmpresaId = val;
            selectedEmpresaName = empresa['NomeEmpresa'] as String;
            selectedCampaignId = null;
            selectedCampaignName = null;
            campanhas = [];
            forms = [];
          });
          _loadCampanhasListener(val);
        },
        items: [
          DropdownMenuItem<String>(
            value: _allCompaniesValue,
            child: Center(
              child: Text(
                'Todas as empresas',
                textAlign: TextAlign.center,
                style: _dropdownTextStyle(isDesktop),
              ),
            ),
          ),
          ...empresas.map((empresa) {
            return DropdownMenuItem<String>(
              value: empresa['id'] as String,
              child: Center(
                child: Text(
                  empresa['NomeEmpresa'] as String,
                  textAlign: TextAlign.center,
                  style: _dropdownTextStyle(isDesktop),
                ),
              ),
            );
          }).toList(),
        ],
        decoration: InputDecoration(
          filled: true,
          fillColor: Theme.of(context).colorScheme.secondary,
          contentPadding: EdgeInsets.symmetric(
            vertical: isDesktop ? 20.0 : 10.0,
            horizontal: 16.0,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
        dropdownColor: Theme.of(context).colorScheme.background,
        selectedItemBuilder: (BuildContext context) {
          return [
            Center(
              child: Text(
                'Todas as empresas',
                textAlign: TextAlign.center,
                style: _dropdownTextStyle(isDesktop),
              ),
            ),
            ...empresas.map((empresa) {
              return Center(
                child: Text(
                  empresa['NomeEmpresa'] as String,
                  textAlign: TextAlign.center,
                  style: _dropdownTextStyle(isDesktop),
                ),
              );
            }).toList(),
          ];
        },
        hint: Center(
          child: Text(
            'Todas as empresas',
            textAlign: TextAlign.center,
            style: _dropdownTextStyle(isDesktop, isHint: true),
          ),
        ),
        icon: SizedBox.shrink(),
        iconSize: 0,
      ),
    );
  }

  Widget _buildCampaignFilter(bool isDesktop) {
    if (selectedEmpresaId == null || campanhas.isEmpty) {
      return SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16.0),
      child: SizedBox(
        height: isDesktop ? 60 : 50,
        child: DropdownButtonFormField<String>(
          isExpanded: true,
          alignment: Alignment.center,
          value: selectedCampaignId ?? _allCampaignsValue,
          onChanged: (val) {
            if (val == null) return;

            if (val == _allCampaignsValue) {
              setState(() {
                selectedCampaignId = null;
                selectedCampaignName = null;
              });
              _setupAllFormsListeners();
              return;
            }

            final campanha = campanhas.firstWhere((item) => item['id'] == val);

            setState(() {
              selectedCampaignId = campanha['id'] as String;
              selectedCampaignName = campanha['nome_campanha'] as String;
            });
            _setupSingleFormListener(campanha['id'] as String);
          },
          items: [
            DropdownMenuItem<String>(
              value: _allCampaignsValue,
              child: Center(
                child: Text(
                  'Todas as campanhas',
                  textAlign: TextAlign.center,
                  style: _dropdownTextStyle(isDesktop),
                ),
              ),
            ),
            ...campanhas.map((campanha) {
              return DropdownMenuItem<String>(
                value: campanha['id'] as String,
                child: Center(
                  child: Text(
                    campanha['nome_campanha'] as String,
                    textAlign: TextAlign.center,
                    style: _dropdownTextStyle(isDesktop),
                  ),
                ),
              );
            }).toList(),
          ],
          decoration: InputDecoration(
            filled: true,
            fillColor: Theme.of(context).colorScheme.secondary,
            contentPadding: EdgeInsets.symmetric(
              vertical: isDesktop ? 20.0 : 10.0,
              horizontal: 0,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
          dropdownColor: Theme.of(context).colorScheme.background,
          selectedItemBuilder: (BuildContext context) {
            return [
              Center(
                child: Text(
                  'Todas as campanhas',
                  textAlign: TextAlign.center,
                  style: _dropdownTextStyle(isDesktop),
                ),
              ),
              ...campanhas.map((campanha) {
                return Center(
                  child: Text(
                    campanha['nome_campanha'] as String,
                    textAlign: TextAlign.center,
                    style: _dropdownTextStyle(isDesktop),
                  ),
                );
              }).toList(),
            ];
          },
          hint: Center(
            child: Text(
              'Selecione a campanha',
              textAlign: TextAlign.center,
              style: _dropdownTextStyle(isDesktop, isHint: true),
            ),
          ),
          icon: SizedBox.shrink(),
          iconSize: 0,
        ),
      ),
    );
  }

  TextStyle _dropdownTextStyle(bool isDesktop, {bool isHint = false}) {
    return TextStyle(
      fontFamily: 'Poppins',
      fontSize: isDesktop ? 18 : 15,
      fontWeight: isHint ? FontWeight.w600 : FontWeight.w500,
      color: Theme.of(context).colorScheme.onSecondary,
    );
  }

  Widget _buildFormsList(bool isDesktop) {
    if (forms.isEmpty) {
      return Center(
        child: Text(
          'Não há formulários criados. Crie um agora mesmo.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: isDesktop ? 18 : 16,
            color: Theme.of(context).colorScheme.onSecondary,
          ),
        ),
      );
    }

    if (selectedEmpresaId == null) {
      final groupedForms = <String, List<Map<String, dynamic>>>{};

      for (final form in _sortedForms()) {
        final empresaId = form['empresa_id'] as String;
        groupedForms.putIfAbsent(empresaId, () => []).add(form);
      }

      return ListView(
        controller: _scrollController,
        children: groupedForms.entries.map((entry) {
          final empresaForms = entry.value;
          final empresaNome = empresaForms.first['empresa_nome'] as String;

          return Padding(
            padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  empresaNome,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isDesktop ? 22 : 18,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                ),
                SizedBox(height: 8),
                ...empresaForms.map((form) => _buildFormCard(form, isDesktop)),
              ],
            ),
          );
        }).toList(),
      );
    }

    final sortedForms = _sortedForms();
    return ListView.builder(
      controller: _scrollController,
      itemCount: sortedForms.length,
      itemBuilder: (context, index) {
        return _buildFormCard(sortedForms[index], isDesktop);
      },
    );
  }

  Widget _buildFormCard(Map<String, dynamic> form, bool isDesktop) {
    final empresaId = form['empresa_id'] as String;
    final campanhaId = form['campanha_id'] as String;
    final formId = form['id'] as String;

    return Card(
      color: Theme.of(context).colorScheme.secondary,
      margin: EdgeInsets.symmetric(horizontal: 0, vertical: 8.0),
      child: ListTile(
        title: Text(
          form['form_name'] ?? 'Formulário sem nome',
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: isDesktop ? 18 : 16,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSecondary,
          ),
        ),
        subtitle: Text(
          'Campanha: ${form['campanha_nome']}',
          style: TextStyle(
            fontFamily: 'Poppins',
            fontWeight: FontWeight.w400,
            fontSize: isDesktop ? 15 : 14,
            color: Theme.of(context).colorScheme.onSecondary,
          ),
        ),
        trailing: Wrap(
          spacing: 4,
          children: [
            IconButton(
              icon: Icon(
                Icons.edit,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => EditFormPage(
                      empresaId: empresaId,
                      campanhaId: campanhaId,
                      formId: formId,
                    ),
                  ),
                ).then((value) {
                  if (value == true) {
                    setState(() {});
                  }
                });
              },
              tooltip: 'Editar Formulário',
            ),
            IconButton(
              icon: Icon(
                Icons.copy,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
              onPressed: () {
                copyFormCode(empresaId, campanhaId, formId);
              },
              tooltip: 'Copiar código do formulário',
            ),
            IconButton(
              icon: Icon(Icons.delete, color: Colors.red),
              onPressed: () {
                _showDeleteConfirmationDialog(empresaId, campanhaId, formId);
              },
              tooltip: 'Excluir Formulário',
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;
    final double appBarHeight = (100.0 - (_scrollOffset / 2)).clamp(0.0, 100.0);
    final double opacity = (1.0 - (_scrollOffset / 100)).clamp(0.0, 1.0);

    if (isLoading) {
      return ConnectivityBanner(
        child: Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (!hasGerenciarFormAccess) {
      return ConnectivityBanner(
        child: Scaffold(
          body: Center(
            child: Text(
              "Você não tem permissão para acessar esta página.",
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 16,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
            ),
          ),
        ),
      );
    }

    return ConnectivityBanner(
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(appBarHeight),
            child: Opacity(
              opacity: opacity,
              child: AppBar(
                toolbarHeight: appBarHeight,
                automaticallyImplyLeading: false,
                flexibleSpace: SafeArea(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16.0),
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
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onBackground,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Voltar',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 14,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Gerenciar Formulários',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color:
                                    Theme.of(context).colorScheme.onSecondary,
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.add,
                            color: Theme.of(context).colorScheme.onBackground,
                            size: 30,
                          ),
                          onPressed: () {
                            _navigateWithBottomToTopTransition(
                              context,
                              CreateForm(),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                surfaceTintColor: Colors.transparent,
                backgroundColor: Theme.of(context).colorScheme.secondary,
              ),
            ),
          ),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                constraints: BoxConstraints(
                    maxWidth: isDesktop ? 1850 : double.infinity),
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 24.0 : 16.0,
                  vertical: 16.0,
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 20),
                    _buildEmpresaFilter(isDesktop),
                    if (selectedEmpresaId != null && campanhas.isNotEmpty)
                      _buildCampaignFilter(isDesktop),
                    SizedBox(height: isDesktop ? 30.0 : 20.0),
                    Expanded(
                      child: _buildFormsList(isDesktop),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
