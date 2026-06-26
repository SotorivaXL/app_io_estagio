import 'package:app_io/auth/providers/auth_provider.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:app_io/util/services/firestore_service.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:provider/provider.dart';
import 'dart:ui';

class CreateForm extends StatefulWidget {
  @override
  _CreateFormState createState() => _CreateFormState();
}

class FieldData {
  TextEditingController nameController;
  TextEditingController hintController;
  String mask;
  Color borderColor;
  double borderRadius;
  Color fieldStartColor;
  Color fieldEndColor;

  // (A) NOVA PROPRIEDADE PARA SABER SE O CAMPO É TRAVADO
  bool isLocked;

  FieldData({
    required this.nameController,
    required this.hintController,
    this.mask = '',
    this.borderColor = Colors.deepPurple,
    this.borderRadius = 8.0,
    this.fieldStartColor = Colors.white,
    this.fieldEndColor = Colors.white,
    this.isLocked = false, // false por padrão
  });
}

class _CreateFormState extends State<CreateForm> {
  final FirestoreService _firestoreService = FirestoreService();
  String? _selectedEmpresaId;
  String? _selectedCampanhaId;
  String? _currentEmpresaId;
  List<Map<String, dynamic>> _empresas = [];
  List<Map<String, dynamic>> _campanhas = [];
  bool _isDevAccount = false;
  bool _hasFormAccess = false;
  bool _isLoadingCompanyContext = true;
  bool _isLoading = false;

  double _scrollOffset = 0.0;

  List<FieldData> _fields = [];
  TextEditingController _redirectUrlController = TextEditingController();

  // Novo campo para o nome do formulário
  TextEditingController _formNameController = TextEditingController();

  // Botão
  Color _buttonStartColor = Colors.blue;
  Color _buttonEndColor = Colors.blueAccent;
  Color _buttonTextColor = Colors.white;
  double _buttonBorderRadius = 8.0;
  Color _buttonHoverColor = Colors.blueGrey;

  // Campos
  Color _inputFocusColor = Colors.blue;

  @override
  void initState() {
    super.initState();
    _loadCompanyContext();
  }

  Future<void> _loadCompanyContext() async {
    setState(() {
      _isLoadingCompanyContext = true;
    });

    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final user = authProvider.user;

      if (user == null) {
        showErrorDialog(context, 'Usuário não está autenticado.', 'Erro');
        return;
      }

      var userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      DocumentSnapshot<Map<String, dynamic>> empresaDoc;
      String empresaId;
      bool hasFormAccess;

      if (userDoc.exists) {
        hasFormAccess = userDoc.data()?['criarForm'] ?? false;
        final createdBy = userDoc.data()?['createdBy'] as String?;
        if (createdBy == null || createdBy.isEmpty) {
          showErrorDialog(
            context,
            'Empresa do usuário não encontrada.',
            'Erro',
          );
          return;
        }
        empresaId = createdBy;
        empresaDoc = await FirebaseFirestore.instance
            .collection('empresas')
            .doc(createdBy)
            .get();
      } else {
        empresaId = user.uid;
        empresaDoc = await FirebaseFirestore.instance
            .collection('empresas')
            .doc(user.uid)
            .get();
        hasFormAccess = empresaDoc.data()?['criarForm'] ?? false;
      }

      if (!empresaDoc.exists) {
        showErrorDialog(context, 'Empresa não encontrada.', 'Erro');
        return;
      }

      if (!hasFormAccess) {
        setState(() {
          _currentEmpresaId = empresaId;
          _hasFormAccess = false;
        });
        showErrorDialog(
          context,
          'Voce nao tem permissao para criar formularios.',
          'Atencao',
        );
        return;
      }

      final empresaData = empresaDoc.data();
      final isDevAccount = empresaData?['isDevAccount'] ?? false;
      final empresaName =
          empresaData?['NomeEmpresa'] as String? ?? 'Nome não disponível';
      final empresas = isDevAccount
          ? await _firestoreService.getEmpresas()
          : [
              {
                'id': empresaId,
                'NomeEmpresa': empresaName,
              },
            ];
      final campanhas = isDevAccount
          ? <Map<String, dynamic>>[]
          : await _firestoreService.getCampanhas(empresaId);

      setState(() {
        _currentEmpresaId = empresaId;
        _hasFormAccess = true;
        _isDevAccount = isDevAccount;
        _empresas = empresas;
        _campanhas = campanhas;
        _selectedEmpresaId = isDevAccount ? null : empresaId;
        _selectedCampanhaId = null;
      });
    } catch (e) {
      showErrorDialog(context, 'Erro ao carregar empresas.', 'Erro');
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingCompanyContext = false;
        });
      }
    }
  }

  Future<void> _loadCampanhas(String empresaId) async {
    try {
      List<Map<String, dynamic>> campanhas =
          await _firestoreService.getCampanhas(empresaId);
      setState(() {
        _campanhas = campanhas;
        _selectedCampanhaId = null; // Resetar a campanha quando a empresa muda
      });
    } catch (e) {
      showErrorDialog(context, 'Erro ao carregar campanha', 'Erro');
    }
  }

  Future<bool> _userCanManageForms() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final user = authProvider.user;

    if (user == null) {
      return false;
    }

    final userDoc = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .get();

    if (userDoc.exists) {
      return userDoc.data()?['criarForm'] ?? false;
    }

    final empresaDoc = await FirebaseFirestore.instance
        .collection('empresas')
        .doc(user.uid)
        .get();

    return empresaDoc.data()?['criarForm'] ?? false;
  }

  void _clearForm() {
    setState(() {
      _selectedEmpresaId = _isDevAccount ? null : _currentEmpresaId;
      _selectedCampanhaId = null;
      _fields.clear();
      _redirectUrlController.clear();
      _formNameController.clear();
    });
  }

  InputDecoration _buildInputDecoration({
    required BuildContext context,
    required String labelText,
    String? hintText,
  }) {
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      labelStyle: TextStyle(
        fontFamily: 'Poppins',
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSecondary,
      ),
      hintStyle: TextStyle(
        fontFamily: 'Poppins',
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: Theme.of(context).colorScheme.onSecondary.withOpacity(0.75),
      ),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 20.0, vertical: 18),
      filled: true,
      fillColor: Theme.of(context).colorScheme.background,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    );
  }

  BoxDecoration _buildColorSwatchDecoration(BuildContext context, Color color) {
    final borderColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Colors.black;

    return BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(
        color: borderColor,
        width: 1,
      ),
    );
  }

  Color _colorPickerConfirmForegroundColor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? Theme.of(context).colorScheme.outline
        : Colors.white;
  }

  ButtonStyle _colorPickerConfirmButtonStyle(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ElevatedButton.styleFrom(
      backgroundColor:
          isDark ? Theme.of(context).colorScheme.primary : Colors.black,
      foregroundColor: _colorPickerConfirmForegroundColor(context),
    );
  }

  Widget _buildSectionCard({
    required BuildContext context,
    required Widget child,
  }) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 1800),
        child: Card(
          color: Theme.of(context).colorScheme.secondary,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: Padding(
            padding: EdgeInsets.all(isDesktop ? 24.0 : 18.0),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(
    BuildContext context, {
    required String title,
    required String subtitle,
    Widget? trailing,
  }) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: isDesktop ? 22 : 18,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: isDesktop ? 14 : 13,
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 16),
          trailing,
        ],
      ],
    );
  }

  Widget _buildFormSetupSection(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: _buildSectionCard(
        context: context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionTitle(
              context,
              title: 'Configurações do formulário',
              subtitle:
                  'Escolha a empresa, a campanha e defina as informações principais do formulário.',
            ),
            const SizedBox(height: 24),
            _buildDropdowns(context),
            const SizedBox(height: 16),
            TextFormField(
              controller: _formNameController,
              decoration: _buildInputDecoration(
                context: context,
                labelText: 'Nome do formulário',
                hintText: 'Ex: Captação de leads da campanha X',
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _redirectUrlController,
              keyboardType: TextInputType.url,
              decoration: _buildInputDecoration(
                context: context,
                labelText: 'URL de redirecionamento',
                hintText: 'https://seudominio.com/obrigado',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDynamicFieldsSection(BuildContext context) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: _buildSectionCard(
        context: context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionTitle(
              context,
              title: 'Campos do formulário',
              subtitle:
                  'Adicione e organize os campos que farão parte do formulário. No primeiro clique, os campos padrão serão criados automaticamente.',
            ),
            const SizedBox(height: 20),
            Align(
              alignment:
                  isDesktop ? Alignment.centerRight : Alignment.centerLeft,
              child: ElevatedButton.icon(
                onPressed: _addField,
                icon: const Icon(Icons.add),
                label: const Text('Adicionar campo'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Theme.of(context).colorScheme.outline,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            if (_fields.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.background,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'Nenhum campo foi adicionado ainda. Use "Adicionar campo" para começar.',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                ),
              )
            else
              _buildDynamicFields(context),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    double appBarHeight = (100.0 - (_scrollOffset / 2)).clamp(0.0, 100.0);
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    if (_isLoadingCompanyContext) {
      return ConnectivityBanner(
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.background,
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (!_hasFormAccess) {
      return ConnectivityBanner(
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.background,
          body: Center(
            child: Text(
              'Voce nao tem permissao para acessar esta pagina.',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 16,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return ConnectivityBanner(
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.background,
          appBar: AppBar(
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
                                color:
                                    Theme.of(context).colorScheme.onBackground,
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
                          'Criar Formulário',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.onSecondary,
                          ),
                        ),
                      ],
                    ),
                    // Botão de adicionar campo
                    const SizedBox(width: 30),
                  ],
                ),
              ),
            ),
            surfaceTintColor: Colors.transparent,
            backgroundColor: Theme.of(context).colorScheme.secondary,
          ),
          body: SafeArea(
            top: true,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.max,
                children: [
                  // Dropdowns
                  _buildFormSetupSection(context),
                  if (false) ...[
                    // Campo Nome do Formulário
                    Padding(
                      padding: const EdgeInsets.all(20.0),
                      child: isDesktop
                          ? Center(
                              child: Container(
                                constraints: BoxConstraints(maxWidth: 1800),
                                // Largura máxima
                                child: TextFormField(
                                  controller: _formNameController,
                                  decoration: InputDecoration(
                                    hintText: 'Nome do Formulário',
                                    hintStyle: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                    contentPadding:
                                        EdgeInsets.symmetric(horizontal: 20.0),
                                    filled: true,
                                    fillColor:
                                        Theme.of(context).colorScheme.secondary,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : TextFormField(
                              controller: _formNameController,
                              decoration: InputDecoration(
                                hintText: 'Nome do Formulário',
                                hintStyle: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                                contentPadding:
                                    EdgeInsets.symmetric(horizontal: 20.0),
                                filled: true,
                                fillColor:
                                    Theme.of(context).colorScheme.secondary,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                    ),

                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(20, 0, 20, 10),
                      child: isDesktop
                          ? Center(
                              child: Container(
                                constraints: BoxConstraints(maxWidth: 1800),
                                // Largura máxima
                                child: TextFormField(
                                  controller: _redirectUrlController,
                                  decoration: InputDecoration(
                                    hintText: 'URL de Redirecionamento',
                                    hintStyle: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                    contentPadding:
                                        EdgeInsets.symmetric(horizontal: 20.0),
                                    filled: true,
                                    fillColor:
                                        Theme.of(context).colorScheme.secondary,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                  keyboardType: TextInputType.url,
                                ),
                              ),
                            )
                          : TextFormField(
                              controller: _redirectUrlController,
                              decoration: InputDecoration(
                                hintText: 'URL de Redirecionamento',
                                hintStyle: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                                contentPadding:
                                    EdgeInsets.symmetric(horizontal: 20.0),
                                filled: true,
                                fillColor:
                                    Theme.of(context).colorScheme.secondary,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                              keyboardType: TextInputType.url,
                            ),
                    ),
                    const SizedBox(height: 15),
                    // Campos dinâmicos
                  ],
                  _buildDynamicFieldsSection(context),

                  // Estilos do botão
                  _buildStyleOptions(context),

                  // Botões
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: _generateHtmlForm,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(25),
                              ),
                            ),
                            child: Text(
                              'Gerar Formulário',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.outline,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _clearForm,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(25),
                              ),
                            ),
                            label: Text(
                              'Limpar Campos',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.outline,
                              ),
                            ),
                          ),
                        ),
                      ],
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

  Widget _buildDropdowns(BuildContext context) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    if (_isLoadingCompanyContext) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Column(
      children: [
        if (_isDevAccount)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(0, 20, 0, 0),
            child: Row(
              mainAxisSize: MainAxisSize.max,
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(20, 0, 20, 0),
                    child: isDesktop
                        ? Center(
                            child: Container(
                              constraints: BoxConstraints(maxWidth: 1800),
                              // Largura máxima
                              child: DropdownButtonFormField<String>(
                                value: _selectedEmpresaId,
                                onChanged: (val) {
                                  setState(() {
                                    _selectedEmpresaId = val;
                                    _loadCampanhas(val!);
                                  });
                                },
                                items: _empresas.map((empresa) {
                                  return DropdownMenuItem<String>(
                                    value: empresa['id'] as String?,
                                    child: Text(
                                      empresa['NomeEmpresa'] != null
                                          ? empresa['NomeEmpresa'] as String
                                          : 'Nome não disponível',
                                      style: TextStyle(
                                        fontFamily: 'Poppins',
                                        fontWeight: FontWeight.w500,
                                        fontSize: 16,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondary,
                                      ),
                                    ),
                                  );
                                }).toList(),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor:
                                      Theme.of(context).colorScheme.secondary,
                                  contentPadding:
                                      EdgeInsetsDirectional.fromSTEB(
                                          20, 0, 20, 0),
                                  border: UnderlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                                hint: Text(
                                  'Selecione a empresa...',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary,
                                  ),
                                ),
                                dropdownColor:
                                    Theme.of(context).colorScheme.background,
                              ),
                            ),
                          )
                        : DropdownButtonFormField<String>(
                            value: _selectedEmpresaId,
                            onChanged: (val) {
                              setState(() {
                                _selectedEmpresaId = val;
                                _loadCampanhas(val!);
                              });
                            },
                            items: _empresas.map((empresa) {
                              return DropdownMenuItem<String>(
                                value: empresa['id'] as String?,
                                child: Text(
                                  empresa['NomeEmpresa'] != null
                                      ? empresa['NomeEmpresa'] as String
                                      : 'Nome não disponível',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontWeight: FontWeight.w500,
                                    fontSize: 16,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary,
                                  ),
                                ),
                              );
                            }).toList(),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor:
                                  Theme.of(context).colorScheme.secondary,
                              contentPadding:
                                  EdgeInsetsDirectional.fromSTEB(20, 0, 20, 0),
                              border: UnderlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            hint: Text(
                              'Selecione a empresa...',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color:
                                    Theme.of(context).colorScheme.onSecondary,
                              ),
                            ),
                            dropdownColor:
                                Theme.of(context).colorScheme.background,
                          ),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(0, 20, 0, 0),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(20, 0, 20, 0),
                  child: isDesktop
                      ? Center(
                          child: Container(
                            constraints: BoxConstraints(maxWidth: 1800),
                            // Largura máxima
                            child: DropdownButtonFormField<String>(
                              value: _selectedCampanhaId,
                              onChanged: (val) {
                                setState(() {
                                  _selectedCampanhaId = val;
                                });
                              },
                              items: _campanhas.map((campanha) {
                                final nomeCampanha = campanha['nome_campanha'];
                                return DropdownMenuItem<String>(
                                  value: campanha['id'] as String?,
                                  child: Text(
                                    nomeCampanha != null
                                        ? nomeCampanha as String
                                        : 'Nome não disponível',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontWeight: FontWeight.w500,
                                      fontSize: 16,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSecondary,
                                    ),
                                  ),
                                );
                              }).toList(),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor:
                                    Theme.of(context).colorScheme.secondary,
                                contentPadding: EdgeInsetsDirectional.fromSTEB(
                                    20, 0, 20, 0),
                                border: UnderlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                              hint: Text(
                                'Selecione a campanha...',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                              dropdownColor:
                                  Theme.of(context).colorScheme.background,
                            ),
                          ),
                        )
                      : DropdownButtonFormField<String>(
                          value: _selectedCampanhaId,
                          onChanged: (val) {
                            setState(() {
                              _selectedCampanhaId = val;
                            });
                          },
                          items: _campanhas.map((campanha) {
                            final nomeCampanha = campanha['nome_campanha'];
                            return DropdownMenuItem<String>(
                              value: campanha['id'] as String?,
                              child: Text(
                                nomeCampanha != null
                                    ? nomeCampanha as String
                                    : 'Nome não disponível',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontWeight: FontWeight.w500,
                                  fontSize: 16,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                            );
                          }).toList(),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Theme.of(context).colorScheme.secondary,
                            contentPadding:
                                EdgeInsetsDirectional.fromSTEB(20, 0, 20, 0),
                            border: UnderlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          hint: Text(
                            'Selecione a campanha...',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          dropdownColor:
                              Theme.of(context).colorScheme.background,
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDynamicFields(BuildContext context) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    // Função auxiliar para construir o card de cada campo
    Widget buildFieldCard(int index) {
      final fieldData = _fields[index];
      return Card(
        color: Theme.of(context).colorScheme.background,
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          child: Column(
            spacing: 10,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Campo ${index + 1}',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSecondary,
                ),
              ),
              if (fieldData.isLocked)
                Text(
                  'Campo padrão bloqueado',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Tooltip(
                    triggerMode: TooltipTriggerMode.tap,
                    richMessage: TextSpan(
                      children: [
                        WidgetSpan(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: 200),
                            // Limita a largura
                            child: Text(
                              "Aviso: use '_' no lugar de espaço e letras minúsculas apenas.",
                              style: TextStyle(
                                color: Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? Colors.white
                                    : Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondary,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: CircleAvatar(
                      backgroundColor: Colors.orange,
                      radius: 12,
                      child: Icon(
                        Icons.warning,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              // CAMPO DO NOME
              TextFormField(
                controller: fieldData.nameController,
                readOnly: fieldData.isLocked,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[a-z_]')),
                ],
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.secondary,
                  labelText: 'Nome do campo',
                  hintText: 'ex: telefone_contato',
                  labelStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // CAMPO DO HINT
              TextFormField(
                controller: fieldData.hintController,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.secondary,
                  labelText: 'Texto de apoio',
                  hintText: 'Ex: Digite seu telefone',
                  labelStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // DROPDOWN MÁSCARA
              DropdownButtonFormField<String>(
                isExpanded: true,
                value: fieldData.mask,
                onChanged: fieldData.isLocked
                    ? null
                    : (value) {
                        setState(() {
                          fieldData.mask = value ?? '';
                        });
                      },
                dropdownColor: Theme.of(context).colorScheme.background,
                items: [
                  {'label': 'Nenhuma', 'value': ''},
                  {'label': 'Telefone', 'value': 'phone'},
                  {'label': 'CPF', 'value': 'cpf'},
                  {'label': 'CNPJ', 'value': 'cnpj'},
                  {'label': 'Data', 'value': 'date'},
                  {'label': 'Email', 'value': 'email'},
                ].map((maskOption) {
                  return DropdownMenuItem<String>(
                    value: maskOption['value'],
                    child: Text(
                      maskOption['label']!,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                  );
                }).toList(),
                selectedItemBuilder: (context) {
                  return [
                    {'label': 'Nenhuma', 'value': ''},
                    {'label': 'Telefone', 'value': 'phone'},
                    {'label': 'CPF', 'value': 'cpf'},
                    {'label': 'CNPJ', 'value': 'cnpj'},
                    {'label': 'Data', 'value': 'date'},
                    {'label': 'Email', 'value': 'email'},
                  ].map((maskOption) {
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        maskOption['label']!,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSecondary,
                        ),
                      ),
                    );
                  }).toList();
                },
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.secondary,
                  labelText: 'Máscara',
                  hintText: 'Selecione o tipo de máscara',
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  labelStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // GRADIENTE
              Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.background,
                  borderRadius: BorderRadius.circular(10),
                ),
                padding:
                    const EdgeInsets.symmetric(vertical: 8.0, horizontal: 12.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Gradiente',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                    Row(
                      children: [
                        GestureDetector(
                          onTap: () => _pickFieldStartColor(index),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: _buildColorSwatchDecoration(
                              context,
                              _fields[index].fieldStartColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => _pickFieldEndColor(index),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: _buildColorSwatchDecoration(
                              context,
                              _fields[index].fieldEndColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // ÍCONE DE DELETAR
              Center(
                child: IconButton(
                  icon: Icon(
                    Icons.delete,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => _removeField(index),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!isDesktop) {
      // Layout mobile: os cards ocupam toda a largura disponível e têm altura flexível.
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: List.generate(_fields.length, (index) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: buildFieldCard(index),
            );
          }),
        ),
      );
    } else {
      // Layout desktop: usa grid com 4 colunas.
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 61),
        child: GridView.builder(
          shrinkWrap: true,
          // Evita conflitos com o SingleChildScrollView
          physics: const NeverScrollableScrollPhysics(),
          // Desabilita o scroll interno
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4, // 4 campos por linha no desktop
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: _fields.length,
          itemBuilder: (context, index) {
            return buildFieldCard(index);
          },
        ),
      );
    }
  }

  Widget _buildStyleOptions(BuildContext context) {
    return kIsWeb
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 55),
            child: Card(
              color: Theme.of(context).colorScheme.secondary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 3,
              child: Padding(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    const SizedBox(height: 20),
                    Text(
                      'Estilo do Botão',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Gradiente do Botão',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GestureDetector(
                                onTap: _pickButtonStartColor,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: _buildColorSwatchDecoration(
                                    context,
                                    _buttonStartColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              GestureDetector(
                                onTap: _pickButtonEndColor,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: _buildColorSwatchDecoration(
                                    context,
                                    _buttonEndColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Cor do Texto do Botão',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: GestureDetector(
                            onTap: _pickButtonTextColor,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: _buildColorSwatchDecoration(
                                context,
                                _buttonTextColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Cor de Hover do Botão',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: GestureDetector(
                            onTap: _pickButtonHoverColor,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: _buildColorSwatchDecoration(
                                context,
                                _buttonHoverColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Cor de Foco dos Campos',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: GestureDetector(
                            onTap: _pickInputFocusColor,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: _buildColorSwatchDecoration(
                                context,
                                _inputFocusColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 4.0, horizontal: 4.5),
                        child: TextField(
                          keyboardType:
                              TextInputType.numberWithOptions(decimal: true),
                          maxLength: 2,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Theme.of(context).colorScheme.background,
                            hintText: 'Arredondamento da Borda (ex: 8.0)',
                            hintStyle: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                            contentPadding:
                                EdgeInsets.symmetric(horizontal: 20.0),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                            counterText: '',
                          ),
                          onChanged: (value) {
                            setState(() {
                              _buttonBorderRadius =
                                  double.tryParse(value) ?? 8.0;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 15),
                  ],
                ),
              ),
            ),
          )
        : Padding(
            padding: const EdgeInsets.all(16.0),
            child: Card(
              color: Theme.of(context).colorScheme.secondary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 3,
              child: Padding(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    const SizedBox(height: 20),
                    Text(
                      'Estilo do Botão',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Gradiente do Botão',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GestureDetector(
                                onTap: _pickButtonStartColor,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: _buildColorSwatchDecoration(
                                    context,
                                    _buttonStartColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              GestureDetector(
                                onTap: _pickButtonEndColor,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: _buildColorSwatchDecoration(
                                    context,
                                    _buttonEndColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Cor do Texto do Botão',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: GestureDetector(
                            onTap: _pickButtonTextColor,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: _buildColorSwatchDecoration(
                                context,
                                _buttonTextColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Cor de Hover do Botão',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: GestureDetector(
                            onTap: _pickButtonHoverColor,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: _buildColorSwatchDecoration(
                                context,
                                _buttonHoverColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 0.2, horizontal: 6),
                        child: ListTile(
                          title: Text(
                            'Cor de Foco dos Campos',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                          ),
                          trailing: GestureDetector(
                            onTap: _pickInputFocusColor,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: _buildColorSwatchDecoration(
                                context,
                                _inputFocusColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.all(10.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: 4.0, horizontal: 4.5),
                        child: TextField(
                          keyboardType:
                              TextInputType.numberWithOptions(decimal: true),
                          maxLength: 2,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Theme.of(context).colorScheme.background,
                            hintText: 'Arredondamento da Borda (ex: 8.0)',
                            hintStyle: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                            contentPadding:
                                EdgeInsets.symmetric(horizontal: 20.0),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                            counterText: '',
                          ),
                          onChanged: (value) {
                            setState(() {
                              _buttonBorderRadius =
                                  double.tryParse(value) ?? 8.0;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 15),
                  ],
                ),
              ),
            ),
          );
  }

  // (E) MESMA FUNÇÃO _addField(), MAS COM A LÓGICA PARA CRIAR 3 CAMPOS SE A LISTA ESTIVER VAZIA
  void _addField() {
    setState(() {
      if (_fields.isEmpty) {
        // Cria 3 campos "fixos": nome, whatsapp, email
        _fields.addAll([
          FieldData(
            nameController: TextEditingController(text: 'nome'),
            hintController: TextEditingController(text: 'Digite seu nome'),
            mask: '', // sem máscara
            isLocked: true, // travado
          ),
          FieldData(
            nameController: TextEditingController(text: 'whatsapp'),
            hintController: TextEditingController(text: 'Digite seu WhatsApp'),
            mask: 'phone', // máscara de telefone
            isLocked: true, // travado
          ),
          FieldData(
            nameController: TextEditingController(text: 'email'),
            hintController: TextEditingController(text: 'digite seu E-mail'),
            mask: 'email', // máscara de email
            isLocked: true, // travado
          ),
        ]);
      } else {
        // Caso contrário, cria só 1 campo padrão
        _fields.add(
          FieldData(
            nameController: TextEditingController(),
            hintController: TextEditingController(),
          ),
        );
      }
    });
  }

  void _removeField(int index) {
    setState(() {
      _fields.removeAt(index);
    });
  }

  Future<void> _pickBorderColor(int index) async {
    Color pickedColor = _fields[index].borderColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor da Borda"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _fields[index].borderColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickFieldStartColor(int index) async {
    Color pickedColor = _fields[index].fieldStartColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor Inicial do Gradiente do Campo"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _fields[index].fieldStartColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickFieldEndColor(int index) async {
    Color pickedColor = _fields[index].fieldEndColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor Final do Gradiente do Campo"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _fields[index].fieldEndColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickButtonStartColor() async {
    Color pickedColor = _buttonStartColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor Inicial do Gradiente do Botão"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _buttonStartColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickButtonEndColor() async {
    Color pickedColor = _buttonEndColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor Final do Gradiente do Botão"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _buttonEndColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickButtonTextColor() async {
    Color pickedColor = _buttonTextColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor do Texto do Botão"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _buttonTextColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickButtonHoverColor() async {
    Color pickedColor = _buttonHoverColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor de Hover do Botão"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _buttonHoverColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickInputFocusColor() async {
    Color pickedColor = _inputFocusColor;
    TextEditingController hexController =
        TextEditingController(text: _colorToHex(pickedColor));

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: Theme.of(context).colorScheme.background,
              title: Text("Escolha a Cor de Foco dos Campos"),
              content: SingleChildScrollView(
                child: Column(
                  children: [
                    ColorPicker(
                      key: ValueKey(pickedColor),
                      pickerColor: pickedColor,
                      onColorChanged: (color) {
                        setStateDialog(() {
                          pickedColor = color;
                          hexController.text = _colorToHex(color);
                        });
                      },
                      enableAlpha: false,
                      displayThumbColor: true,
                    ),
                    TextField(
                      controller: hexController,
                      decoration: const InputDecoration(
                        labelText: "Código Hexadecimal",
                        hintText: "#FFFFFF",
                      ),
                      onChanged: (value) {
                        final hexValue = value.replaceAll('#', '');
                        if (hexValue.length == 6) {
                          try {
                            final newColor =
                                Color(int.parse("FF" + hexValue, radix: 16));
                            setStateDialog(() {
                              pickedColor = newColor;
                            });
                          } catch (e) {
                            // Trate o erro se necessário
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text(
                    "Cancelar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ElevatedButton(
                  style: _colorPickerConfirmButtonStyle(context),
                  child: Text(
                    "Selecionar",
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _colorPickerConfirmForegroundColor(context),
                    ),
                  ),
                  onPressed: () {
                    setState(() {
                      _inputFocusColor = pickedColor;
                    });
                    Navigator.of(context).pop();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _generateHtmlForm() async {
    final canManageForms = await _userCanManageForms();
    if (!mounted) return;

    if (!canManageForms) {
      setState(() {
        _hasFormAccess = false;
      });
      showErrorDialog(
        context,
        'Voce nao tem permissao para criar formularios.',
        'Atencao',
      );
      return;
    }

    if (_selectedEmpresaId == null ||
        _selectedCampanhaId == null ||
        _redirectUrlController.text.isEmpty ||
        _formNameController.text.isEmpty) {
      showErrorDialog(
          context,
          'Por favor selecione uma empresa, uma campanha, insira o nome do formulário e a URL de redirecionamento!',
          'Atenção');
      return;
    }

    // Validação dos nomes dos campos
    final RegExp validNamePattern = RegExp(r'^[a-z]+(?:_[a-z]+)*$');
    for (int i = 0; i < _fields.length; i++) {
      String fieldName = _fields[i].nameController.text;
      if (!validNamePattern.hasMatch(fieldName)) {
        showErrorDialog(
            context,
            "O nome do campo '$fieldName' é inválido. Use apenas letras minúsculas e separe as palavras com '_' (sem espaços).",
            "Erro de Validação");
        setState(() {
          _isLoading = false;
        });
        return;
      }
    }

    setState(() {
      _isLoading = true;
    });

    try {
      String webhookUrl =
          "https://us-central1-app-io-1c16f.cloudfunctions.net/addLead";

      String maskScripts = '';
      String fieldsHtml = '';

      // ----------------------------------------------------------------
      // (1) STRING AUXILIAR PARA ARMAZENAR IDS DE CAMPOS COM mask == 'phone'
      // ----------------------------------------------------------------
      String phoneFieldsJS = '';

      for (int i = 0; i < _fields.length; i++) {
        FieldData fieldData = _fields[i];
        String fieldName = fieldData.nameController.text.isNotEmpty
            ? fieldData.nameController.text
            : 'campo_${i + 1}';

        // Determinar o tipo de input
        String inputType = 'text';
        if (fieldData.mask == 'email') {
          inputType = 'email';
        }

        if (fieldData.mask.isNotEmpty) {
          String maskFunctionName = 'applyMask${i}';
          String maskScript = '';
          if (fieldData.mask == 'phone') {
            maskScript = '''
        function $maskFunctionName(input) {
          var x = input.value.replace(/\\D/g, '');
          x = x.substring(0, 11);
          var formatted = '';
          if (x.length > 0) {
            if (x.length <= 2) {
              formatted = '(' + x;
            } else if (x.length <= 7) {
              formatted = '(' + x.substring(0,2) + ') ' + x.substring(2);
            } else {
              formatted = '(' + x.substring(0,2) + ') ' + x.substring(2,7) + '-' + x.substring(7);
            }
          }
          input.value = formatted;
        }
        ''';

            // ----------------------------------------------------------------
            // (2) SE FOR TELEFONE, ADICIONAMOS ESTE ID NO ARRAY phoneFieldsJS
            // ----------------------------------------------------------------
            phoneFieldsJS += "'$fieldName',";
          } else if (fieldData.mask == 'cpf') {
            maskScript = '''
        function $maskFunctionName(input) {
          var x = input.value.replace(/\\D/g, '');
          x = x.substring(0, 11);
          var formatted = '';
          if (x.length > 0) {
            if (x.length <= 3) {
              formatted = x;
            } else if (x.length <= 6) {
              formatted = x.substring(0,3) + '.' + x.substring(3);
            } else if (x.length <= 9) {
              formatted = x.substring(0,3) + '.' + x.substring(3,6) + '.' + x.substring(6);
            } else {
              formatted = x.substring(0,3) + '.' + x.substring(3,6) + '.' + x.substring(6,9) + '-' + x.substring(9);
            }
          }
          input.value = formatted;
        }
        ''';
          } else if (fieldData.mask == 'cnpj') {
            maskScript = '''
        function $maskFunctionName(input) {
          var x = input.value.replace(/\\D/g, '');
          x = x.substring(0, 14);
          var formatted = '';
          if (x.length > 0) {
            if (x.length <= 2) {
              formatted = x;
            } else if (x.length <= 5) {
              formatted = x.substring(0,2) + '.' + x.substring(2);
            } else if (x.length <= 8) {
              formatted = x.substring(0,2) + '.' + x.substring(2,5) + '.' + x.substring(5);
            } else if (x.length <= 12) {
              formatted = x.substring(0,2) + '.' + x.substring(2,5) + '.' + x.substring(5,8) + '/' + x.substring(8);
            } else {
              formatted = x.substring(0,2) + '.' + x.substring(2,5) + '.' + x.substring(5,8) + '/' + x.substring(8,12) + '-' + x.substring(12);
            }
          }
          input.value = formatted;
        }
        ''';
          } else if (fieldData.mask == 'date') {
            maskScript = '''
        function $maskFunctionName(input) {
          var x = input.value.replace(/\\D/g, '');
          x = x.substring(0, 8);
          var formatted = '';
          if (x.length > 0) {
            if (x.length <= 2) {
              formatted = x;
            } else if (x.length <= 4) {
              formatted = x.substring(0,2) + '/' + x.substring(2);
            } else {
              formatted = x.substring(0,2) + '/' + x.substring(2,4) + '/' + x.substring(4);
            }
          }
          input.value = formatted;
        }
        ''';
          }
          maskScripts += '<script>$maskScript</script>';
        }

        // Adicionar o atributo 'required' para tornar o campo obrigatório
        String requiredAttribute = 'required';

        // Gerar o campo de input
        String inputField = '''
      <div style="border-radius: ${fieldData.borderRadius}px; padding: 2px; background: linear-gradient(45deg, ${_colorToHex(fieldData.fieldStartColor)}, ${_colorToHex(fieldData.fieldEndColor)});">
        <input type="$inputType" id="$fieldName" name="$fieldName" placeholder="${fieldData.hintController.text}" value="" style="border: none; border-image: linear-gradient(45deg, ${_colorToHex(fieldData.fieldStartColor)}, ${_colorToHex(fieldData.fieldEndColor)}) 1; border-radius: ${fieldData.borderRadius}px; font-family: 'Montserrat', sans-serif; font-size: 16px; padding: 8px; margin: 0; width: 100%; box-sizing: border-box; background-color: white; cursor: pointer;" ${fieldData.mask.isNotEmpty && fieldData.mask != 'email' ? 'oninput="applyMask${i}(this)"' : ''} $requiredAttribute>
      </div>
      <br>
      ''';

        fieldsHtml += inputField;
      }

      // ----------------------------------------------------------------
      // (3) CRIAMOS UM <script> PARA DECLARAR O ARRAY phoneFields NO HTML
      // SOMENTE SE phoneFieldsJS NÃO ESTIVER VAZIO
      // ----------------------------------------------------------------
      String phoneFieldsScript = phoneFieldsJS.isNotEmpty
          ? """
        <script>
          var phoneFields = [ $phoneFieldsJS ];
        </script>
        """
          : "";

      String htmlForm = '''
          <html>
          <head>
            <title>Formulário</title>
            <style>
              @import url('https://fonts.googleapis.com/css2?family=Montserrat:wght@400&display=swap');
              body { font-family: 'Montserrat', sans-serif; font-size: 16px; }
              input[type="text"] {
                font-family: 'Montserrat', sans-serif;
                font-size: 16px;
                padding: 8px;
                margin-bottom: 8px;
                width: 100%;
                box-sizing: border-box;
              }
              input[type="text"]:focus {
                outline: none;
                border-color: ${_colorToHex(_inputFocusColor)};
              }
              input[type="submit"] {
                background: linear-gradient(45deg, ${_colorToHex(_buttonStartColor)}, ${_colorToHex(_buttonEndColor)});
                border: none;
                border-radius: ${_buttonBorderRadius}px;
                color: ${_colorToHex(_buttonTextColor)};
                font-family: 'Montserrat', sans-serif;
                font-size: 16px;
                padding: 12px;
                width: 100%;
                cursor: pointer;
                margin-top: 16px;
              }
              input[type="submit"]:hover {
                background-color: ${_colorToHex(_buttonHoverColor)};
              }
              /* Estilos para mensagens de erro/sucesso */
      .message {
        max-width: 400px;
        margin: 10px auto;
        padding: 10px;
        border-radius: 8px;
        text-align: center;
        display: none;
      }
      .message.success {
        background-color: #d4edda;
        color: #155724;
        border: 1px solid #c3e6cb;
      }
      .message.error {
        background-color: #f8d7da;
        color: #721c24;
        border: 1px solid #f5c6cb;
      }
            </style>
            $maskScripts
            $phoneFieldsScript  <!-- AQUI ESTÁ O SCRIPT PARA DECLARAR phoneFields -->
          </head>
          <body>
            <form id="leadForm">
              <input type="hidden" name="empresa_id" value="$_selectedEmpresaId">
              <input type="hidden" name="nome_campanha" value="$_selectedCampanhaId">
              <input type="hidden" name="redirect_url" value="${_redirectUrlController.text}">
              $fieldsHtml
              <input type="submit" value="Enviar Formulário">
            </form>
            
            <!-- Mensagens de feedback -->
    <div id="successMessage" class="message success"></div>
    <div id="errorMessage" class="message error"></div>
    
    <script>
      document.addEventListener('DOMContentLoaded', function() {
        const form = document.getElementById('leadForm'); // Seleciona o formulário pelo ID
        const successMessage = document.getElementById('successMessage');
        const errorMessage = document.getElementById('errorMessage');

        if (!form) {
          console.error('Formulário não encontrado!');
          return;
        }
        console.log('Formulário encontrado.');

        form.addEventListener('submit', async function(event) {
          event.preventDefault(); // Evita a submissão padrão do formulário
          console.log('Evento de submissão interceptado.');

          const submitBtn = form.querySelector('input[type="submit"], button[type="submit"]');
          if (submitBtn) {
            submitBtn.disabled = true;
            if (submitBtn.tagName.toLowerCase() === 'input') {
              submitBtn.value = 'Enviando...';
            } else {
              submitBtn.innerText = 'Enviando...';
            }
            console.log('Botão de submissão desabilitado e texto alterado.');
          }

          // Ocultar mensagens anteriores
          successMessage.style.display = 'none';
          errorMessage.style.display = 'none';

          // Coleta os dados do formulário
          const formData = new FormData(form);
          const data = {};
          formData.forEach((value, key) => { data[key] = value });
          console.log('Dados do formulário coletados:', data);

          // ----------------------------------------------------------------
          // (4) VERIFICAÇÃO DO TAMANHO DO TELEFONE NO FORMATO (XX) XXXXX-XXXX
          // ----------------------------------------------------------------
          // Se a variável phoneFields existir, verificamos cada campo
          if (typeof phoneFields !== 'undefined') {
            for (var i = 0; i < phoneFields.length; i++) {
              var phoneValue = document.getElementById(phoneFields[i]).value;
              // Verifica se NÃO tem exatamente 15 caracteres
              if (phoneValue.length !== 15) {
                errorMessage.textContent = 'O telefone deve estar no formato (99) 91234-5678.';
                errorMessage.style.display = 'block';
                console.log('Erro de formatação de telefone em:', phoneFields[i], '->', phoneValue);

                if (submitBtn) {
                  submitBtn.disabled = false;
                  if (submitBtn.tagName.toLowerCase() === 'input') {
                    submitBtn.value = 'Enviar Formulário';
                  } else {
                    submitBtn.innerText = 'Enviar Formulário';
                  }
                  console.log('Botão de submissão reabilitado após erro de formatação de telefone.');
                }
                return; // Cancela o envio do form
              }
            }
          }

          try {
            const response = await fetch('$webhookUrl', { // Verifique se esta URL está correta
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
              },
              body: JSON.stringify(data),
            });
            console.log('Requisição enviada. Status:', response.status);

            const result = await response.json();
            console.log('Resposta recebida:', result);

            if (response.ok) {
              // Sucesso: exibe mensagem e redireciona
              successMessage.textContent = result.message;
              successMessage.style.display = 'block';
              console.log('Lead adicionado com sucesso. Redirecionando...');
              window.location.href = result.redirectUrl;
            } else if (response.status === 409) {
              // Duplicata: exibe mensagem de erro e reabilita o botão
              errorMessage.textContent = result.message;
              errorMessage.style.display = 'block';
              console.log('Duplicata detectada:', result.message);
              if (submitBtn) {
                submitBtn.disabled = false;
                if (submitBtn.tagName.toLowerCase() === 'input') {
                  submitBtn.value = 'Enviar Formulário';
                } else {
                  submitBtn.innerText = 'Enviar Formulário';
                }
                console.log('Botão de submissão reabilitado.');
              }
            } else {
              // Outros erros: exibe mensagem de erro e reabilita o botão
              errorMessage.textContent = result.message || 'Houve um erro ao enviar o formulário. Por favor, tente novamente.';
              errorMessage.style.display = 'block';
              console.log('Erro ao enviar formulário:', result.message);
              if (submitBtn) {
                submitBtn.disabled = false;
                if (submitBtn.tagName.toLowerCase() === 'input') {
                  submitBtn.value = 'Enviar Formulário';
                } else {
                  submitBtn.innerText = 'Enviar Formulário';
                }
                console.log('Botão de submissão reabilitado após erro.');
              }
            }
          } catch (error) {
            console.error('Erro na requisição:', error);
            errorMessage.textContent = 'Houve um erro ao enviar o formulário. Por favor, tente novamente.';
            errorMessage.style.display = 'block';
            if (submitBtn) {
              submitBtn.disabled = false;
              if (submitBtn.tagName.toLowerCase() === 'input') {
                submitBtn.value = 'Enviar Formulário';
              } else {
                submitBtn.innerText = 'Enviar Formulário';
              }
              console.log('Botão de submissão reabilitado após erro na requisição.');
            }
          }
        });
      });
    </script>
          </body>
          </html>
          ''';

      // Salvar os dados do formulário no Firestore
      Map<String, dynamic> formData = {
        'empresa_id': _selectedEmpresaId,
        'campanha_id': _selectedCampanhaId,
        'form_name': _formNameController.text, // Novo campo
        'redirect_url': _redirectUrlController.text,
        'html_form': htmlForm,
        'fields': _fields.map((field) {
          return {
            'name': field.nameController.text,
            'hint': field.hintController.text,
            'mask': field.mask,
            'borderColor': _colorToHex(field.borderColor),
            'borderRadius': field.borderRadius,
            'fieldStartColor': _colorToHex(field.fieldStartColor),
            'fieldEndColor': _colorToHex(field.fieldEndColor),
          };
        }).toList(),
        'buttonStartColor': _colorToHex(_buttonStartColor),
        'buttonEndColor': _colorToHex(_buttonEndColor),
        'buttonTextColor': _colorToHex(_buttonTextColor),
        'buttonBorderRadius': _buttonBorderRadius,
        'buttonHoverColor': _colorToHex(_buttonHoverColor),
        'inputFocusColor': _colorToHex(_inputFocusColor),
        'timestamp': FieldValue.serverTimestamp(),
      };

      // Referência à coleção 'forms' dentro da campanha selecionada
      CollectionReference formsCollection = FirebaseFirestore.instance
          .collection('empresas')
          .doc(_selectedEmpresaId)
          .collection('campanhas') // Certifique-se de que o nome está correto
          .doc(_selectedCampanhaId)
          .collection('forms');

      await formsCollection.add(formData);

      Clipboard.setData(ClipboardData(text: htmlForm));
      showErrorDialog(
          context,
          'Formulário HTML gerado e copiado com sucesso para a área de transferência',
          'Sucesso');
    } catch (e) {
      showErrorDialog(context,
          'Falha ao gerar formulário, tente novamente mais tarde!', 'Atenção');
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  String _colorToHex(Color color) {
    return '#${color.value.toRadixString(16).substring(2).padLeft(6, '0')}';
  }
}
