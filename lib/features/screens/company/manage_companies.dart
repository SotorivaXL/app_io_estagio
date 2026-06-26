import 'dart:async';
import 'package:app_io/auth/providers/auth_provider.dart';
import 'package:app_io/features/screens/company/add_company.dart';
import 'package:app_io/features/screens/company/edit_companies.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/CustomWidgets/CustomTabBar/custom_tabBar.dart';
import 'package:app_io/util/utils.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class ManageCompanies extends StatefulWidget {
  @override
  _ManageCompaniesState createState() => _ManageCompaniesState();
}

class _ManageCompaniesState extends State<ManageCompanies> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userDocSubscription;
  bool hasGerenciarParceirosAccess = false;
  bool isLoading = true;
  bool _hasShownPermissionRevokedDialog = false;

  ScrollController _scrollController = ScrollController();
  double _scrollOffset = 0.0;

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

  Future<void> _determineUserDocumentAndListen() async {
    setState(() {
      isLoading = true;
    });

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final user = authProvider.user;

    if (user != null) {
      try {
        DocumentSnapshot<Map<String, dynamic>> userDoc = await FirebaseFirestore
            .instance
            .collection('empresas')
            .doc(user.uid)
            .get();

        if (userDoc.exists) {
          _listenToUserDocument('empresas', user.uid);
        } else {
          userDoc = await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .get();

          if (userDoc.exists) {
            _listenToUserDocument('users', user.uid);
          } else {
            print("Documento do usuário não encontrado nas coleções 'empresas' ou 'users'.");
            setState(() {
              isLoading = false;
            });
          }
        }
      } catch (e) {
        print("Erro ao recuperar as permissões do usuário: $e");
        setState(() {
          isLoading = false;
        });
      }
    } else {
      print("Usuário não está autenticado.");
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
        _updatePermissions(userDoc);
      } else {
        print("Documento do usuário não encontrado na coleção '$collectionName'.");
      }
    });
  }

  void _updatePermissions(DocumentSnapshot<Map<String, dynamic>> userDoc) {
    final userData = userDoc.data();
    if (!mounted) return;

    setState(() {
      hasGerenciarParceirosAccess = userData?['gerenciarParceiros'] ?? false;
      isLoading = false;
    });

    if (!hasGerenciarParceirosAccess) {
      if (!_hasShownPermissionRevokedDialog) {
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
                      'Permissão Revogada',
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
                        Navigator.of(context).pop(); // Fechar o BottomSheet
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        padding: EdgeInsets.symmetric(horizontal: 32, vertical: 12),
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

          // Após o diálogo ser fechado, redirecionar o usuário
          if (mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (context) => CustomTabBarPage()),
            );
          }
        });
      }
    } else {
      _hasShownPermissionRevokedDialog = false; // Reseta caso a permissão volte
    }
  }

  @override
  void dispose() {
    _userDocSubscription?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _navigateWithBottomToTopTransition(BuildContext context, Widget page) {
    Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => page,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          const begin = Offset(0.0, 1.0); // Começa de baixo para cima
          const end = Offset.zero;
          const curve = Curves.easeInOut; // Animação suave

          final tween = Tween(begin: begin, end: end).chain(CurveTween(curve: curve));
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

  Future<void> deleteCompany(String companyId) async {
    try {
      HttpsCallable callable =
      FirebaseFunctions.instance.httpsCallable('deleteCompany');
      final result = await callable.call(<String, dynamic>{
        'companyId': companyId,
      });

      if (result.data['success'] == true) {
        showErrorDialog(context,
            "Empresa e usuários vinculados excluídos com sucesso!", "Sucesso");
      } else {
        showErrorDialog(
            context, "Erro ao excluir empresa e usuários vinculados.", "Erro");
      }
    } on FirebaseFunctionsException catch (e) {
      print('Erro na Cloud Function: ${e.code} - ${e.message}');
      showErrorDialog(
          context, "Erro ao excluir empresa e usuários vinculados.", "Erro");
    } catch (e) {
      print('Erro desconhecido: $e');
      showErrorDialog(
          context, "Erro ao excluir empresa e usuários vinculados.", "Erro");
    }
  }

  Future<void> _softDeleteCompany(String companyId) async {
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('deleteCompany');
      final result = await callable.call(<String, dynamic>{
        'companyId': companyId,
      });
      final resultData = Map<String, dynamic>.from(result.data as Map);
      final success = resultData['success'] == true;
      final message = (resultData['message']?.toString().isNotEmpty ?? false)
          ? resultData['message'].toString()
          : success
              ? 'Parceiro excluído com sucesso!'
              : 'Erro ao excluir parceiro.';
      showErrorDialog(context, message, success ? 'Sucesso' : 'Erro');
    } on FirebaseFunctionsException catch (e) {
      showErrorDialog(context, e.message ?? 'Erro ao excluir parceiro.', 'Erro');
    } catch (e) {
      showErrorDialog(context, 'Erro ao excluir parceiro.', 'Erro');
    }
  }

  void _showDeleteConfirmationDialog(String companyId, String userEmail) {
    showModalBottomSheet(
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
                'Excluir Parceiro',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
              SizedBox(height: 16.0),
              Text(
                'Você tem certeza que deseja excluir esta empresa? "ESTA AÇÃO NÃO PODE SER DESFEITA!"',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 16,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 24.0),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop(); // Fechar o BottomSheet
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      padding: EdgeInsets.symmetric(horizontal: 32, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20.0),
                      ),
                    ),
                    child: Text(
                      'Cancelar',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 16,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop(); // Fechar o BottomSheet
                      _softDeleteCompany(companyId); // Excluir a empresa e o usuário
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      padding: EdgeInsets.symmetric(horizontal: 32, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20.0),
                      ),
                    ),
                    child: Text(
                      'Excluir',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 16,
                        color: Theme.of(context).colorScheme.outline,
                      ),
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

  Map<String, dynamic> _companyData(
    DocumentSnapshot<Map<String, dynamic>> company,
  ) {
    return company.data() ?? <String, dynamic>{};
  }

  String _stringField(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value?.toString() ?? '';
  }

  bool _boolField(Map<String, dynamic> data, String key) {
    return data[key] == true;
  }

  bool _isActiveRecord(Map<String, dynamic> data) {
    return data['isDeleted'] != true;
  }

  int _intField(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    // ---------------------------------------------------------
    // 1) Detecta se é desktop pela largura (> 1024, por exemplo)
    // ---------------------------------------------------------
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    double appBarHeight = (100.0 - (_scrollOffset / 2)).clamp(0.0, 100.0);
    double tabBarHeight = (kBottomNavigationBarHeight - (_scrollOffset / 2))
        .clamp(0.0, kBottomNavigationBarHeight)
        .ceilToDouble();
    double opacity = (1.0 - (_scrollOffset / 100)).clamp(0.0, 1.0);

    // Definindo a física com base na visibilidade da AppBar e TabBar
    final pageViewPhysics = (appBarHeight > 0 && tabBarHeight > 0)
        ? AlwaysScrollableScrollPhysics()
        : NeverScrollableScrollPhysics();

    if (isLoading) {
      return ConnectivityBanner(
        child: Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (!hasGerenciarParceirosAccess) {
      // Opcionalmente, você pode retornar uma tela vazia ou apenas uma mensagem
      return ConnectivityBanner(
        child: Scaffold(
          body: Container(),
        ),
      );
    } else {
      final authProvider = Provider.of<AuthProvider>(context);
      final user = authProvider.user;
      final currentUserId = user?.uid;

      // ---------------------------------------------------------
      // 2) Retorna a tela normalmente, mas com o body adaptado:
      //    - Se for desktop, adiciona um Container com maxWidth
      // ---------------------------------------------------------
      return ConnectivityBanner(
        child: GestureDetector(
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
                          // Botão de voltar e título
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
                                        color: Theme.of(context).colorScheme.onSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Parceiros',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                            ],
                          ),
                          // Ícone no canto direito
                          IconButton(
                            icon: Icon(
                              Icons.add_business,
                              color: Theme.of(context).colorScheme.onBackground,
                              size: 30,
                            ),
                            onPressed: () async {
                              _navigateWithBottomToTopTransition(context, AddCompany());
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

            // ----------------------------------------------------
            // 3) Aqui aplicamos o "Container" com maxWidth para
            //    a versão desktop. Note que o conteúdo é o mesmo,
            //    apenas está dentro do Container caso seja desktop.
            // ----------------------------------------------------
            body: isDesktop
                ? Center(
              child: Container(
                constraints: BoxConstraints(maxWidth: 1850),
                child: SafeArea(
                  top: true,
                  child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('empresas')
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return Center(child: CircularProgressIndicator());
                      }

                      if (snapshot.hasError) {
                        return Center(child: Text('Erro ao carregar empresas'));
                      }

                      if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                        return Center(child: Text('Nenhuma empresa encontrada'));
                      }

                      final companies = snapshot.data!.docs;

                      // Filtrar as empresas com base em isDevAccount e currentUserId
                      final filteredCompanies = companies.where((company) {
                        final companyData = _companyData(company);
                        final isDevAccount =
                            _boolField(companyData, 'isDevAccount');
                        final companyId = company.id;
                        if (!_isActiveRecord(companyData)) {
                          return false;
                        }
                        if (isDevAccount == true) {
                          return (companyId == currentUserId);
                        } else {
                          return true;
                        }
                      }).toList();

                      return ListView.builder(
                        controller: _scrollController,
                        itemCount: filteredCompanies.length,
                        itemBuilder: (context, index) {
                          final company = filteredCompanies[index];
                          final companyData = _companyData(company);
                          final nomeEmpresa =
                              _stringField(companyData, 'NomeEmpresa');
                          final contract =
                              _stringField(companyData, 'contract');

                          return Card(
                            elevation: 4,
                            color: Theme.of(context).colorScheme.secondary,
                            margin: EdgeInsets.only(left: 10, right: 10, top: 20),
                            child: Container(
                              padding: EdgeInsets.all(10), // Aumenta o padding para desktop
                              child: ListTile(
                                contentPadding: EdgeInsets.all(8), // Aumenta o padding interno do ListTile
                                title: Text(
                                  nomeEmpresa,
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontWeight: FontWeight.w600,
                                    fontSize: 18, // Aumenta o tamanho da fonte para desktop
                                    color: Theme.of(context).colorScheme.onSecondary,
                                  ),
                                ),
                                subtitle: Text(
                                  'Contrato: $contract',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontWeight: FontWeight.w400,
                                    fontSize: 16, // Aumenta o tamanho da fonte para desktop
                                    color: Theme.of(context).colorScheme.onSecondary,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        Icons.edit,
                                        color: Theme.of(context).colorScheme.onSecondary,
                                        size: 30, // Aumenta o tamanho do ícone para desktop
                                      ),
                                      onPressed: () {
                                        _navigateWithBottomToTopTransition(
                                          context,
                                          EditCompanies(
                                            companyId: company.id,
                                            nomeEmpresa: nomeEmpresa,
                                            email:
                                                _stringField(companyData, 'email'),
                                            contract: contract,
                                            cnpj: _stringField(companyData, 'cnpj'),
                                            founded:
                                                _stringField(companyData, 'founded'),
                                            countArtsValue: _intField(
                                              companyData,
                                              'countArtsValue',
                                            ),
                                            countVideosValue: _intField(
                                              companyData,
                                              'countVideosValue',
                                            ),
                                            dashboard:
                                                _boolField(companyData, 'dashboard'),
                                            leads:
                                                _boolField(companyData, 'leads'),
                                            gerenciarColaboradores: _boolField(
                                              companyData,
                                              'gerenciarColaboradores',
                                            ),
                                            configurarDash: _boolField(
                                              companyData,
                                              'configurarDash',
                                            ),
                                            criarCampanha: _boolField(
                                              companyData,
                                              'criarCampanha',
                                            ),
                                            criarForm:
                                                _boolField(companyData, 'criarForm'),
                                            copiarTelefones: _boolField(
                                              companyData,
                                              'copiarTelefones',
                                            ),
                                            alterarSenha: _boolField(
                                              companyData,
                                              'alterarSenha',
                                            ),
                                            executarAPIs: _boolField(
                                              companyData,
                                              'executarAPIs',
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        Icons.delete,
                                        color: Colors.red,
                                        size: 30, // Aumenta o tamanho do ícone para desktop
                                      ),
                                      onPressed: () {
                                        _showDeleteConfirmationDialog(
                                          company.id,
                                          _stringField(companyData, 'email'),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
            )
                : SafeArea(
              top: true,
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('empresas')
                    .snapshots(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return Center(child: CircularProgressIndicator());
                  }

                  if (snapshot.hasError) {
                    return Center(child: Text('Erro ao carregar empresas'));
                  }

                  if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                    return Center(child: Text('Nenhuma empresa encontrada'));
                  }

                  final companies = snapshot.data!.docs;

                  final filteredCompanies = companies.where((company) {
                    final companyData = _companyData(company);
                    final isDevAccount =
                        _boolField(companyData, 'isDevAccount');
                    final companyId = company.id;
                    if (!_isActiveRecord(companyData)) {
                      return false;
                    }
                    if (isDevAccount == true) {
                      return (companyId == currentUserId);
                    } else {
                      return true;
                    }
                  }).toList();

                  return ListView.builder(
                    controller: _scrollController,
                    itemCount: filteredCompanies.length,
                    itemBuilder: (context, index) {
                      final company = filteredCompanies[index];
                      final companyData = _companyData(company);
                      final nomeEmpresa =
                          _stringField(companyData, 'NomeEmpresa');
                      final contract = _stringField(companyData, 'contract');

                      return Card(
                        elevation: 4,
                        color: Theme.of(context).colorScheme.secondary,
                        margin: EdgeInsets.only(left: 10, right: 10, top: 20),
                        child: ListTile(
                          title: Text(
                            nomeEmpresa,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          subtitle: Text(
                            'Contrato: $contract',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontWeight: FontWeight.w400,
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(
                                  Icons.edit,
                                  color: Theme.of(context).colorScheme.onSecondary,
                                ),
                                onPressed: () {
                                  _navigateWithBottomToTopTransition(
                                    context,
                                    EditCompanies(
                                      companyId: company.id,
                                      nomeEmpresa: nomeEmpresa,
                                      email: _stringField(companyData, 'email'),
                                      contract: contract,
                                      cnpj: _stringField(companyData, 'cnpj'),
                                      founded:
                                          _stringField(companyData, 'founded'),
                                      countArtsValue: _intField(
                                        companyData,
                                        'countArtsValue',
                                      ),
                                      countVideosValue: _intField(
                                        companyData,
                                        'countVideosValue',
                                      ),
                                      dashboard:
                                          _boolField(companyData, 'dashboard'),
                                      leads: _boolField(companyData, 'leads'),
                                      gerenciarColaboradores: _boolField(
                                        companyData,
                                        'gerenciarColaboradores',
                                      ),
                                      configurarDash: _boolField(
                                        companyData,
                                        'configurarDash',
                                      ),
                                      criarCampanha: _boolField(
                                        companyData,
                                        'criarCampanha',
                                      ),
                                      criarForm:
                                          _boolField(companyData, 'criarForm'),
                                      copiarTelefones: _boolField(
                                        companyData,
                                        'copiarTelefones',
                                      ),
                                      alterarSenha: _boolField(
                                        companyData,
                                        'alterarSenha',
                                      ),
                                      executarAPIs: _boolField(
                                        companyData,
                                        'executarAPIs',
                                      ),
                                    ),
                                  );
                                },
                              ),
                              IconButton(
                                icon: Icon(Icons.delete, color: Colors.red),
                                onPressed: () {
                                  _showDeleteConfirmationDialog(
                                    company.id,
                                    _stringField(companyData, 'email'),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      );
    }
  }
}
