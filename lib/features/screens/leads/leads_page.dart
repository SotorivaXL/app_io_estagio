import 'dart:convert';
import 'dart:io';

import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/CustomWidgets/LeadCard/lead_card.dart';
import 'package:app_io/util/utils.dart';
import 'package:async/async.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shimmer/shimmer.dart';

class LeadsPage extends StatefulWidget {
  const LeadsPage({super.key});

  @override
  _LeadsPageState createState() => _LeadsPageState();
}

class _LeadsPageState extends State<LeadsPage> {
  String? userName;
  bool hasLeadsAccess = false;
  bool hasDashboardAccess = false;
  String? selectedCampaignId;
  String? selectedCampaignName;
  String? selectedStatus;
  bool isScrollingDown = false;
  List<Map<String, dynamic>> allLeads = [];
  String? empresaId;
  bool isLoading = true;
  int totalLeads = 0; // Inicialmente zero
  bool areLeadsLoaded = false;
  List<Map<String, dynamic>> leadsData = [];
  bool _isExportingCsv = false;
  String _searchQuery = ''; // Variável de pesquisa

  final ScrollController _scrollController = ScrollController();

  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _getUserData().then((_) {
      if (empresaId != null) {
        _loadLeads(empresaId!);
      }
    });
    _scrollController.addListener(_scrollListener);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_scrollListener);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _deleteLead(BuildContext context, String empresaId,
      String campaignId, String leadId, Map<String, dynamic> leadData) async {
    print('Iniciando deleção do lead: $leadId');

    try {
      print('Confirmado deletar lead: $leadId');
      // Deletar o lead do Firestore
      await FirebaseFirestore.instance
          .collection('empresas')
          .doc(empresaId)
          .collection('campanhas')
          .doc(campaignId)
          .collection('leads')
          .doc(leadId)
          .delete();

      print('Lead deletado com sucesso: $leadId');

      // Atualizar o total de leads, se necessário
      await _updateTotalLeads();
    } catch (e) {
      print('Erro ao deletar o lead: $e');
    }
  }

  void _scrollListener() {
    if (_scrollController.position.userScrollDirection ==
        ScrollDirection.reverse) {
      if (!isScrollingDown) {
        setState(() {
          isScrollingDown = true;
        });
      }
    } else if (_scrollController.position.userScrollDirection ==
        ScrollDirection.forward) {
      if (isScrollingDown) {
        setState(() {
          isScrollingDown = false;
        });
      }
    }
  }

  String formatFieldLabel(String field) {
    // Se for 'cpf' ou 'cnpj', retorna todo em maiúsculas
    if (field.toLowerCase() == 'cpf' || field.toLowerCase() == 'cnpj') {
      return field.toUpperCase();
    }
    // Se contém underscore, é composto por mais de uma palavra
    if (field.contains('_')) {
      return field.split('_').map((word) {
        if (word.isEmpty) return word;
        return word[0].toUpperCase() + word.substring(1).toLowerCase();
      }).join(' ');
    }
    // Se for apenas uma palavra, capitaliza apenas a primeira letra
    return field[0].toUpperCase() + field.substring(1).toLowerCase();
  }

  void _filterLeads() {
    setState(() {
      if (_searchQuery.isEmpty) {
        // Quando não há pesquisa, reseta os dados e o total
        leadsData = List<Map<String, dynamic>>.from(allLeads);
      } else {
        // Filtra os leads com base na pesquisa
        leadsData = allLeads
            .where((lead) =>
                (lead['nome']?.toLowerCase() ?? '').contains(_searchQuery))
            .toList();
      }
      totalLeads = leadsData.length; // Atualiza o total com base em leadsData
    });
  }

  Widget _buildSearchIcon() {
    return _searchQuery.isNotEmpty
        ? IconButton(
            icon: Icon(Icons.close),
            onPressed: () {
              setState(() {
                _searchQuery = '';
                leadsData = List<Map<String, dynamic>>.from(
                    allLeads); // Reset leadsData
              });
            },
          )
        : Icon(Icons.search);
  }

  Future<void> _loadLeads(String empresaId) async {
    final allLeads = await _getAllLeadsStream(empresaId).first;
    setState(() {
      this.allLeads = allLeads; // Salva todos os leads
      leadsData = List<Map<String, dynamic>>.from(
          allLeads); // Exibe todos os leads inicialmente
      totalLeads = leadsData.length; // Inicializa o total de leads
      areLeadsLoaded = true;
    });
  }

  Future<void> _getUserData() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user != null) {
      try {
        String? foundEmpresaId;

        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();

        if (userDoc.exists) {
          foundEmpresaId = userDoc['createdBy'];
        }

        if (foundEmpresaId == null) {
          final empresaDoc = await FirebaseFirestore.instance
              .collection('empresas')
              .doc(user.uid)
              .get();

          if (empresaDoc.exists) {
            foundEmpresaId = user.uid;
          }
        }

        if (foundEmpresaId != null) {
          setState(() {
            empresaId = foundEmpresaId;
          });
        } else {
          showErrorDialog(context, 'Documento não encontrado.', 'Atenção');
        }
      } catch (e) {
        showErrorDialog(context, 'Erro ao carregar os dados: $e', 'Erro');
      } finally {
        // Aguarde pelo menos 1 segundo antes de remover o carregamento
        Future.delayed(Duration(seconds: 1), () {
          if (mounted) {
            // Verifica se o widget ainda está montado
            setState(() {
              isLoading = false;
            });
          }
        });
      }
    } else {
      showErrorDialog(context, 'Você não está autenticado.', 'Atenção');
      setState(() {
        isLoading = false;
      });
    }
  }

  Stream<List<Map<String, dynamic>>> _getAllLeadsStream(
      String empresaId) async* {
    final campaignsSnapshot = await FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .collection('campanhas')
        .get();

    List<Stream<List<Map<String, dynamic>>>> leadStreams =
        campaignsSnapshot.docs.map((campaignDoc) {
      return campaignDoc.reference
          .collection('leads')
          .snapshots()
          .map((leadsSnapshot) {
        return leadsSnapshot.docs.map((leadDoc) {
          Map<String, dynamic> leadData = leadDoc.data();
          leadData['leadId'] = leadDoc.id;
          leadData['campaignId'] = campaignDoc.id;
          leadData['empresaId'] = empresaId;

          // Tratar campos nulos
          leadData['timestamp'] = leadData['timestamp'] ?? Timestamp.now();
          leadData['status'] = leadData['status'] ?? 'Aguardando';

          return leadData;
        }).toList();
      });
    }).toList();

    yield* StreamZip(leadStreams).map((listOfLeadLists) {
      final allLeads = listOfLeadLists.expand((leads) => leads).toList();
      allLeads.sort((a, b) {
        Timestamp timestampA = a['timestamp'];
        Timestamp timestampB = b['timestamp'];
        return timestampB.compareTo(timestampA);
      });
      return allLeads;
    });
  }

  void _showLeadDetails(BuildContext context, Map<String, dynamic> leadData,
      Function(String) onStatusChanged) {
    print('Exibindo detalhes do lead: ${leadData['leadId']}');

    // Cria uma cópia completa dos dados para restauração posterior
    final Map<String, dynamic> originalLeadData =
        Map<String, dynamic>.from(leadData);

    // Variáveis para exibição
    String? formattedDate;
    if (originalLeadData['timestamp'] != null &&
        originalLeadData['timestamp'] is Timestamp) {
      final timestamp = originalLeadData['timestamp'] as Timestamp;
      final dateTime = timestamp.toDate();
      formattedDate =
          'Entrou em ${DateFormat('dd/MM/yyyy').format(dateTime)} às ${DateFormat('HH:mm').format(dateTime)}';
    }

    final String? nome = originalLeadData['nome'];
    final String? email = originalLeadData['email'];
    final String? whatsapp = originalLeadData['whatsapp'];
    String status = originalLeadData['status'] ?? 'Aguardando';

    final String? leadId = originalLeadData['leadId'];
    final String? empresaId = originalLeadData['empresaId'];
    final String? campaignId = originalLeadData['campaignId'];

    if (leadId == null || empresaId == null || campaignId == null) {
      showErrorDialog(
        context,
        'Dados incompletos para exibir os detalhes do lead.',
        'Erro',
      );
      return;
    }

    // Filtro das variáveis que não devem ser exibidas
    final Map<String, dynamic> filteredLeadData = {
      for (var entry in originalLeadData.entries)
        if (entry.key != 'redirect_url' &&
            entry.key != 'empresa_id' &&
            entry.key != 'nome' &&
            entry.key != 'email' &&
            entry.key != 'nome_campanha' &&
            entry.key != 'timestamp' &&
            entry.key != 'whatsapp' &&
            entry.key != 'leadId' &&
            entry.key != 'campaignId' &&
            entry.key != 'empresaId' &&
            entry.key != 'status')
          entry.key: entry.value
    };

    // Detecta se o dispositivo é desktop
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
              backgroundColor: Theme.of(context).colorScheme.secondary,
              child: ConstrainedBox(
                constraints: isDesktop
                    ? BoxConstraints(
                        maxWidth: 600, // Define a largura máxima para desktop
                        maxHeight: 600, // Define a altura máxima para desktop
                      )
                    : BoxConstraints(
                        maxWidth: double.infinity,
                        maxHeight: double.infinity,
                      ),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Título e Data
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Detalhes do Lead',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontWeight: FontWeight.w700,
                                fontSize: 24, // Aumentado para desktop
                                color:
                                    Theme.of(context).colorScheme.onSecondary,
                                overflow: TextOverflow.ellipsis,
                              ),
                              maxLines: 1,
                            ),
                            if (formattedDate != null)
                              Text(
                                formattedDate,
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 14, // Aumentado para desktop
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSecondary
                                      .withOpacity(0.8),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                maxLines: 1,
                              ),
                            const SizedBox(height: 20),
                            // Status com opção de mudança
                            GestureDetector(
                              onTap: () {
                                _showStatusSelectionDialog(
                                  context,
                                  leadId,
                                  empresaId,
                                  campaignId,
                                  (newStatus) {
                                    FirebaseFirestore.instance
                                        .collection('empresas')
                                        .doc(empresaId)
                                        .collection('campanhas')
                                        .doc(campaignId)
                                        .collection('leads')
                                        .doc(leadId)
                                        .update({'status': newStatus}).then(
                                            (_) {
                                      Navigator.of(context)
                                          .pop(); // Fecha o popup automaticamente
                                      onStatusChanged(
                                          newStatus); // Atualiza o card sem recarregar
                                    }).catchError((e) {
                                      showErrorDialog(
                                          context,
                                          'Erro ao atualizar status: $e',
                                          'Erro');
                                    });
                                  },
                                );
                              },
                              child: Chip(
                                label: Text(
                                  status,
                                  style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.outline,
                                    fontFamily: 'Poppins',
                                    fontSize: 16, // Aumentado para desktop
                                    fontWeight: FontWeight.w500,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  maxLines: 1,
                                ),
                                backgroundColor: _getStatusColor(status),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(25),
                                  side: BorderSide(
                                    color: _getStatusColor(status),
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        // Conteúdo do Lead
                        SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (nome != null)
                                _buildDetailRow('Nome', nome, context,
                                    maxLines: isDesktop ? 1 : 2,
                                    fontSize: isDesktop ? 18 : 16),
                              if (email != null)
                                _buildDetailRow('E-mail', email, context,
                                    maxLines: isDesktop ? 1 : 2,
                                    fontSize: isDesktop ? 18 : 16),
                              if (whatsapp != null)
                                _buildDetailRow('WhatsApp', whatsapp, context,
                                    maxLines: isDesktop ? 1 : 2,
                                    fontSize: isDesktop ? 18 : 16),
                              // Depois (com a formatação do label):
                              ...filteredLeadData.entries.map((entry) {
                                return _buildDetailRow(
                                    formatFieldLabel(entry.key),
                                    entry.value.toString(),
                                    context,
                                    maxLines: isDesktop ? 2 : 1,
                                    fontSize: isDesktop ? 18 : 16);
                              }).toList(),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        // Ações
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            ElevatedButton(
                              onPressed: () {
                                print(
                                    'Botão "Deletar Lead" pressionado para o lead: $leadId');
                                showDialog(
                                  context: context,
                                  builder: (BuildContext dialogContext) {
                                    return AlertDialog(
                                      title: Text('Confirmar Deleção'),
                                      content: Text(
                                        'Tem certeza de que deseja deletar este lead?',
                                        style: TextStyle(
                                            fontFamily: 'Poppins',
                                            fontSize: 16),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () {
                                            print(
                                                'Deleção cancelada para o lead: $leadId');
                                            Navigator.pop(dialogContext);
                                          },
                                          child: Text(
                                            'Cancelar',
                                            style: TextStyle(
                                              fontFamily: 'Poppins',
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSecondary,
                                            ),
                                          ),
                                        ),
                                        ElevatedButton(
                                          onPressed: () {
                                            print(
                                                'Usuário confirmou deleção para o lead: $leadId');
                                            Navigator.pop(dialogContext);
                                            Navigator.pop(
                                                context); // Fecha o popup de detalhes
                                            _deleteLead(
                                                context,
                                                empresaId,
                                                campaignId,
                                                leadId,
                                                originalLeadData);
                                          },
                                          child: Text(
                                            'Deletar',
                                            style: TextStyle(
                                              fontFamily: 'Poppins',
                                              fontWeight: FontWeight.bold,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onError,
                                            ),
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Theme.of(context)
                                                .colorScheme
                                                .error,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                );
                              },
                              child: Text(
                                'Deletar Lead',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 16, // Aumentado para desktop
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    Theme.of(context).colorScheme.error,
                              ),
                            ),
                            const SizedBox(width: 10),
                            TextButton(
                              onPressed: () {
                                print(
                                    'Botão "Fechar" pressionado para o lead: $leadId');
                                Navigator.pop(context);
                              },
                              child: Text(
                                'Fechar',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: 16, // Aumentado para desktop
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRow(
    String label,
    String value,
    BuildContext context, {
    int maxLines = 2,
    double fontSize = 16, // Novo parâmetro para tamanho da fonte
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label:',
            style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: 14, // Tamanho fixo para o label
              color: Theme.of(context).colorScheme.onSecondary,
              overflow: TextOverflow.ellipsis,
            ),
            maxLines: 1,
          ),
          Text(
            value,
            style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: fontSize, // Tamanho variável para o valor
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSecondary,
              overflow: TextOverflow.ellipsis,
            ),
            maxLines: maxLines,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Detecta se o dispositivo é desktop com base na largura da tela
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;

    return ConnectivityBanner(
      child: Scaffold(
        body: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(10, 20, 10, 0),
          child: isDesktop
              ? Container(
                  constraints: BoxConstraints(
                    maxWidth: 1850, // Define a largura máxima para desktop
                  ),
                  padding: EdgeInsets.symmetric(
                      horizontal: 50), // 50px de padding nas laterais
                  child: isLoading
                      ? CustomScrollView(
                          slivers: [
                            _buildShimmerEffect(),
                          ],
                        )
                      : (empresaId == null
                          ? Align(
                              alignment: Alignment.topCenter,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 20.0),
                                child: Text(
                                  'Erro: Empresa não encontrada.',
                                  style: TextStyle(
                                    fontSize: 18,
                                    color: Colors.red,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            )
                          : _buildCampanhasStream(empresaId!)),
                )
              : isLoading
                  ? CustomScrollView(
                      slivers: [
                        _buildShimmerEffect(),
                      ],
                    )
                  : (empresaId == null
                      ? Center(child: Text('Erro: Empresa não encontrada.'))
                      : _buildCampanhasStream(empresaId!)),
        ),
      ),
    );
  }

  Future<void> _updateTotalLeads() async {
    try {
      int leadsCount = 0;

      // Referência à coleção de campanhas
      CollectionReference campanhasRef = FirebaseFirestore.instance
          .collection('empresas')
          .doc(empresaId)
          .collection('campanhas');

      QuerySnapshot campanhasSnapshot = await campanhasRef.get();

      for (var campanha in campanhasSnapshot.docs) {
        // Se uma campanha específica estiver selecionada, ignore as outras
        if (selectedCampaignId != null && campanha.id != selectedCampaignId) {
          continue;
        }

        CollectionReference leadsRef = campanha.reference.collection('leads');

        if (selectedStatus != null && selectedStatus != 'Sem Filtros') {
          if (selectedStatus == 'Aguardando') {
            // Contar leads com status 'Aguardando'
            QuerySnapshot leadsSnapshotAguardando =
                await leadsRef.where('status', isEqualTo: 'Aguardando').get();

            // Contar leads sem o campo 'status'
            QuerySnapshot leadsSnapshotSemStatus =
                await leadsRef.where('status', isEqualTo: null).get();

            leadsCount += leadsSnapshotAguardando.docs.length +
                leadsSnapshotSemStatus.docs.length;
          } else {
            // Contar leads com status igual ao selecionado
            QuerySnapshot leadsSnapshot =
                await leadsRef.where('status', isEqualTo: selectedStatus).get();

            leadsCount += leadsSnapshot.docs.length;
          }
        } else {
          // Sem filtro de status: contar todos os leads
          QuerySnapshot leadsSnapshot = await leadsRef.get();
          leadsCount += leadsSnapshot.docs.length;
        }
      }

      setState(() {
        totalLeads = leadsCount;
      });
    } catch (e) {
      print('Erro ao atualizar total de leads: $e');
      // Opcional: Exibir uma mensagem de erro para o usuário
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao atualizar total de leads: $e')),
      );
    }
  }

  Future<void> _loadCampaignLeads(String empresaId, String campaignId) async {
    final campaignLeads = await FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .collection('campanhas')
        .doc(campaignId)
        .collection('leads')
        .orderBy('timestamp', descending: true)
        .get();

    setState(() {
      leadsData = campaignLeads.docs.map((doc) {
        Map<String, dynamic> leadData = doc.data();
        leadData['leadId'] = doc.id;
        leadData['campaignId'] = campaignId;
        leadData['empresaId'] = empresaId;
        return leadData;
      }).toList();
      areLeadsLoaded = true;
    });

    await _updateTotalLeads(); // Atualiza totalLeads com base nos filtros atuais
  }

  List<Map<String, dynamic>> _applyLocalLeadFilters(
      List<Map<String, dynamic>> sourceLeads) {
    final filteredLeads = sourceLeads.where((leadData) {
      final status = leadData['status'] ?? 'Aguardando';
      final nome = leadData['nome']?.toString().toLowerCase() ?? '';

      return (selectedStatus == null ||
              selectedStatus == 'Sem Filtros' ||
              status == selectedStatus) &&
          (selectedCampaignId == null ||
              leadData['campaignId'] == selectedCampaignId) &&
          nome.contains(_searchQuery);
    }).toList();

    filteredLeads.sort((a, b) {
      final timestampA = a['timestamp'] is Timestamp
          ? a['timestamp'] as Timestamp
          : Timestamp.now();
      final timestampB = b['timestamp'] is Timestamp
          ? b['timestamp'] as Timestamp
          : Timestamp.now();
      return timestampB.compareTo(timestampA);
    });

    return filteredLeads;
  }

  Future<List<Map<String, dynamic>>> _fetchLeadsForCsv() async {
    if (empresaId == null) {
      return [];
    }

    final campaignsRef = FirebaseFirestore.instance
        .collection('empresas')
        .doc(empresaId)
        .collection('campanhas');

    final List<Map<String, dynamic>> collectedLeads = [];

    if (selectedCampaignId != null) {
      final campaignDoc = await campaignsRef.doc(selectedCampaignId).get();
      if (!campaignDoc.exists) {
        return [];
      }

      final leadsSnapshot = await campaignDoc.reference
          .collection('leads')
          .orderBy('timestamp', descending: true)
          .get();

      for (final leadDoc in leadsSnapshot.docs) {
        final leadData = Map<String, dynamic>.from(leadDoc.data());
        leadData['leadId'] = leadDoc.id;
        leadData['campaignId'] = selectedCampaignId;
        leadData['empresaId'] = empresaId;
        leadData['nome_campanha'] =
            campaignDoc.data()?['nome_campanha'] ?? selectedCampaignName ?? '';
        leadData['timestamp'] = leadData['timestamp'] ?? Timestamp.now();
        leadData['status'] = leadData['status'] ?? 'Aguardando';
        collectedLeads.add(leadData);
      }
    } else {
      final campaignsSnapshot = await campaignsRef.get();

      for (final campaignDoc in campaignsSnapshot.docs) {
        final leadsSnapshot = await campaignDoc.reference
            .collection('leads')
            .orderBy('timestamp', descending: true)
            .get();

        for (final leadDoc in leadsSnapshot.docs) {
          final leadData = Map<String, dynamic>.from(leadDoc.data());
          leadData['leadId'] = leadDoc.id;
          leadData['campaignId'] = campaignDoc.id;
          leadData['empresaId'] = empresaId;
          leadData['nome_campanha'] = leadData['nome_campanha'] ??
              campaignDoc.data()['nome_campanha'] ??
              '';
          leadData['timestamp'] = leadData['timestamp'] ?? Timestamp.now();
          leadData['status'] = leadData['status'] ?? 'Aguardando';
          collectedLeads.add(leadData);
        }
      }
    }

    return _applyLocalLeadFilters(collectedLeads);
  }

  String _normalizeLeadValueForCsv(dynamic value) {
    if (value == null) {
      return '';
    }

    if (value is Timestamp) {
      final dateTime = value.toDate();
      return DateFormat('dd/MM/yyyy HH:mm').format(dateTime);
    }

    if (value is DateTime) {
      return DateFormat('dd/MM/yyyy HH:mm').format(value);
    }

    if (value is List) {
      return value.map(_normalizeLeadValueForCsv).join(' | ');
    }

    if (value is Map) {
      return jsonEncode(value);
    }

    return value.toString();
  }

  String _escapeCsvField(String value) {
    final sanitized = value.replaceAll('"', '""');
    return '"$sanitized"';
  }

  String _formatCsvHeader(String key) {
    switch (key) {
      case 'timestamp':
        return 'Data de Entrada';
      case 'nome_campanha':
        return 'Campanha';
      case 'leadId':
        return 'Lead ID';
      case 'campaignId':
        return 'Campaign ID';
      case 'empresaId':
        return 'Empresa ID';
      default:
        return formatFieldLabel(key);
    }
  }

  Future<void> _exportLeadsCsv() async {
    if (_isExportingCsv) {
      return;
    }

    setState(() {
      _isExportingCsv = true;
    });

    try {
      final leadsToExport = await _fetchLeadsForCsv();

      if (leadsToExport.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nenhum lead encontrado para exportar em CSV.'),
          ),
        );
        return;
      }

      const preferredOrder = [
        'timestamp',
        'status',
        'nome_campanha',
        'nome',
        'email',
        'whatsapp',
      ];
      const excludedKeys = {
        'redirect_url',
      };

      final dynamicKeys = <String>{};
      for (final lead in leadsToExport) {
        dynamicKeys.addAll(lead.keys);
      }

      dynamicKeys.removeWhere(excludedKeys.contains);

      final orderedKeys = <String>[
        ...preferredOrder.where(dynamicKeys.contains),
        ...dynamicKeys.where((key) => !preferredOrder.contains(key)).toList()
          ..sort(),
      ];

      final buffer = StringBuffer();
      buffer.writeln(
        orderedKeys
            .map((key) => _escapeCsvField(_formatCsvHeader(key)))
            .join(','),
      );

      for (final lead in leadsToExport) {
        final row = orderedKeys
            .map(
              (key) => _escapeCsvField(
                _normalizeLeadValueForCsv(lead[key]),
              ),
            )
            .join(',');
        buffer.writeln(row);
      }

      final directory = await getApplicationDocumentsDirectory();
      final exportDirectory = Directory(
        '${directory.path}${Platform.pathSeparator}exports',
      );

      if (!await exportDirectory.exists()) {
        await exportDirectory.create(recursive: true);
      }

      final fileName =
          'leads_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.csv';
      final file = File(
        '${exportDirectory.path}${Platform.pathSeparator}$fileName',
      );

      await file.writeAsString(buffer.toString(), flush: true);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('CSV salvo em ${file.path}'),
          action: SnackBarAction(
            label: 'Abrir',
            onPressed: () {
              OpenFile.open(file.path);
            },
          ),
        ),
      );

      await OpenFile.open(file.path);
    } catch (e) {
      if (!mounted) return;
      showErrorDialog(context, 'Erro ao exportar CSV: $e', 'Erro');
    } finally {
      if (mounted) {
        setState(() {
          _isExportingCsv = false;
        });
      }
    }
  }

  Widget _buildExportCsvButton() {
    return Tooltip(
      message: 'Exportar CSV',
      child: OutlinedButton.icon(
        onPressed: _isExportingCsv ? null : _exportLeadsCsv,
        icon: _isExportingCsv
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
              )
            : Icon(
                Icons.file_download_outlined,
                size: 18,
                color: Theme.of(context).colorScheme.tertiary,
              ),
        label: Text(
          'CSV',
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSecondary,
          ),
        ),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          side: BorderSide(
            color: Theme.of(context).colorScheme.tertiary.withOpacity(0.35),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          backgroundColor: Theme.of(context).colorScheme.secondary,
        ),
      ),
    );
  }

  Widget _buildCampanhasStream(String empresaId) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('empresas')
          .doc(empresaId)
          .collection('campanhas')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text('Erro ao carregar campanhas: ${snapshot.error}'),
          );
        }

        if (!snapshot.hasData ||
            snapshot.connectionState == ConnectionState.waiting) {
          return CustomScrollView(
            slivers: [
              _buildShimmerEffect(),
            ],
          );
        }

        final campanhas = snapshot.data?.docs ?? [];

        if (campanhas.isEmpty) {
          return Center(
            child: Text(
              'Nenhuma campanha disponível',
              style: TextStyle(fontSize: 16, color: Colors.grey),
            ),
          );
        }

        return CustomScrollView(
          slivers: [
            SliverAppBar(
              pinned: false,
              floating: true,
              automaticallyImplyLeading: false,
              expandedHeight:
                  130, // Aumentado para acomodar o campo de pesquisa
              backgroundColor: Theme.of(context).colorScheme.background,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              flexibleSpace: FlexibleSpaceBar(
                background: Container(
                  color: Theme.of(context).colorScheme.background,
                  padding: const EdgeInsets.symmetric(horizontal: 20.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      // Campo de pesquisa com texto ao lado direito
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: TextField(
                              controller:
                                  _searchController, // Usa o controlador para manter o texto
                              onChanged: (value) {
                                _searchQuery = value
                                    .toLowerCase(); // Atualiza a variável de pesquisa
                              },
                              onSubmitted: (value) {
                                setState(() {
                                  _filterLeads(); // Executa a pesquisa ao pressionar Enter
                                });
                              },
                              decoration: InputDecoration(
                                hintText: 'Pesquisar leads',
                                hintStyle: TextStyle(
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                  fontFamily: 'Poppins',
                                  fontSize: 14,
                                ),
                                filled: true,
                                fillColor:
                                    Theme.of(context).colorScheme.secondary,
                                contentPadding: EdgeInsets.symmetric(
                                    horizontal: 15, vertical: 15),
                                border: UnderlineInputBorder(
                                  borderRadius: BorderRadius.circular(15),
                                  borderSide: BorderSide.none,
                                ),
                                suffixIcon: IconButton(
                                  icon: Icon(_searchQuery.isNotEmpty
                                      ? Icons.close
                                      : Icons.search),
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                  onPressed: () {
                                    if (_searchQuery.isNotEmpty) {
                                      setState(() {
                                        _searchQuery = '';
                                        _searchController
                                            .clear(); // Limpa o texto da barra
                                        leadsData =
                                            List<Map<String, dynamic>>.from(
                                                allLeads); // Reseta os leads
                                        totalLeads = leadsData
                                            .length; // Atualiza o total de leads
                                      });
                                    } else {
                                      setState(() {
                                        _filterLeads(); // Executa a pesquisa ao clicar no botão de busca
                                      });
                                    }
                                  },
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                              width: 30), // Espaço entre a SearchBar e o texto
                          Padding(
                            padding: EdgeInsets.only(right: 10),
                            child: Column(
                              children: [
                                Text(
                                  'Total',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                SizedBox(height: 4),
                                Text(
                                  '$totalLeads', // Exibe o total atualizado dinamicamente
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 8),
                      // Ícones de filtro e campanha
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              PopupMenuButton<String>(
                                color: Theme.of(context).colorScheme.secondary,
                                icon: Icon(Icons.campaign, size: 30),
                                offset: Offset(0, 40),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                onSelected: (value) async {
                                  setState(() {
                                    isLoading = true; // Ativa o Shimmer
                                    selectedCampaignId =
                                        value == 'Todas' ? null : value;
                                    selectedCampaignName = value == 'Todas'
                                        ? 'Todas'
                                        : campanhas.firstWhere((campanha) =>
                                            campanha.id ==
                                            value)['nome_campanha'];
                                    leadsData
                                        .clear(); // Limpa os leads visíveis
                                  });

                                  if (selectedCampaignId != null) {
                                    await _loadCampaignLeads(
                                        empresaId, selectedCampaignId!);
                                  } else {
                                    await _loadLeads(
                                        empresaId); // Carrega todos os leads
                                  }

                                  await _updateTotalLeads(); // Atualiza totalLeads com base nos filtros atuais

                                  setState(() {
                                    isLoading = false; // Desativa o Shimmer
                                  });
                                },
                                itemBuilder: (context) {
                                  return [
                                    PopupMenuItem<String>(
                                      value: 'Todas',
                                      child: Text(
                                        'Todas',
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSecondary,
                                        ),
                                      ),
                                    ),
                                    ...campanhas.map((campanha) {
                                      return PopupMenuItem<String>(
                                        value: campanha.id,
                                        child: Text(
                                          campanha['nome_campanha'],
                                          style: TextStyle(
                                            fontFamily: 'Poppins',
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSecondary,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ];
                                },
                              ),
                              SizedBox(width: 4),
                              Text(
                                (selectedCampaignName == null ||
                                        selectedCampaignName == 'Todas')
                                    ? ''
                                    : selectedCampaignName!,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              _buildExportCsvButton(),
                              SizedBox(width: 10),
                              Text(
                                (selectedStatus == null ||
                                        selectedStatus == 'Sem Filtros')
                                    ? ''
                                    : selectedStatus!,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color:
                                      Theme.of(context).colorScheme.onSecondary,
                                ),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                softWrap: false,
                              ),
                              SizedBox(width: 4),
                              PopupMenuButton<String>(
                                color: Theme.of(context).colorScheme.secondary,
                                icon: Icon(Icons.filter_list, size: 30),
                                offset: Offset(0, 40),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                onSelected: (value) async {
                                  setState(() {
                                    selectedStatus = value;
                                    isLoading = true; // Ativa o Shimmer
                                  });

                                  await _updateTotalLeads(); // Atualiza totalLeads com base nos filtros atuais

                                  setState(() {
                                    isLoading = false; // Desativa o Shimmer
                                  });
                                },
                                itemBuilder: (context) => [
                                  'Sem Filtros',
                                  'Aguardando',
                                  'Atendendo',
                                  'Venda',
                                  'Recusado'
                                ].map((status) {
                                  return PopupMenuItem<String>(
                                    value: status,
                                    child: Text(
                                      status,
                                      style: TextStyle(
                                        fontFamily: 'Poppins',
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondary,
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            selectedCampaignId != null
                ? _buildLeadsStream(empresaId, selectedCampaignId!)
                : _buildAllLeadsView(empresaId),
          ],
        );
      },
    );
  }

  Widget _buildShimmerEffect() {
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          return Shimmer.fromColors(
            baseColor: Theme.of(context).colorScheme.onSecondaryContainer,
            highlightColor: Theme.of(context).colorScheme.onTertiaryContainer,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: 10.0, horizontal: 16.0),
              child: Container(
                height: 100.0,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.tertiary,
                  borderRadius: BorderRadius.circular(10.0),
                ),
              ),
            ),
          );
        },
        childCount: 6, // Número de placeholders
      ),
    );
  }

  Widget _buildLeadsStream(String empresaId, String campaignId) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('empresas')
          .doc(empresaId)
          .collection('campanhas')
          .doc(campaignId)
          .collection('leads')
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return SliverToBoxAdapter(
              child: Center(
                  child: Text('Erro ao carregar os leads: ${snapshot.error}')));
        }

        if (!snapshot.hasData ||
            snapshot.connectionState == ConnectionState.waiting) {
          return _buildShimmerEffect(); // Exibe o Shimmer durante o carregamento
        }

        final leads = snapshot.data?.docs ?? [];

        if (leads.isEmpty) {
          return SliverToBoxAdapter(
            child: Center(
              child: Text(
                'Nenhum lead disponível',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            ),
          );
        }

        // Filtrar leads com base no status e na pesquisa
        final filteredLeads = leads.where((lead) {
          final data = lead.data() as Map<String, dynamic>;
          final status = data['status'] ?? 'Aguardando';
          final nome = data['nome']?.toLowerCase() ?? '';

          return (selectedStatus == null ||
                  selectedStatus == 'Sem Filtros' ||
                  status == selectedStatus) &&
              nome.contains(_searchQuery);
        }).toList();

        if (filteredLeads.isEmpty) {
          return SliverToBoxAdapter(
            child: Center(
              child: Text(
                'Nenhum lead encontrado para a pesquisa atual',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            ),
          );
        }

        return SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final lead = filteredLeads[index];
              final leadData = Map<String, dynamic>.from(lead.data() as Map);
              leadData['leadId'] = lead.id;
              leadData['empresaId'] = empresaId;
              leadData['campaignId'] = campaignId;
              leadData['status'] =
                  leadData['status'] ?? 'Aguardando'; // Define status padrão

              return LeadCard(
                leadData: leadData,
                onTap: (data) => _showLeadDetails(
                  context,
                  data,
                  (newStatus) async {
                    setState(() {
                      leadData['status'] = newStatus;
                    });

                    // Atualizar o status no Firestore
                    await FirebaseFirestore.instance
                        .collection('empresas')
                        .doc(empresaId)
                        .collection('campanhas')
                        .doc(campaignId)
                        .collection('leads')
                        .doc(lead.id)
                        .update({'status': newStatus});

                    await _updateTotalLeads(); // Atualiza o total após a alteração
                  },
                ),
                onStatusChanged: (newStatus) async {
                  setState(() {
                    leadData['status'] = newStatus;
                  });

                  // Atualizar o status no Firestore
                  await FirebaseFirestore.instance
                      .collection('empresas')
                      .doc(empresaId)
                      .collection('campanhas')
                      .doc(campaignId)
                      .collection('leads')
                      .doc(lead.id)
                      .update({'status': newStatus});

                  await _updateTotalLeads(); // Atualiza o total após a alteração
                },
                statusColor:
                    _getStatusColor(leadData['status'] ?? 'Aguardando'),
              );
            },
            childCount: filteredLeads.length,
          ),
        );
      },
    );
  }

  Widget _buildAllLeadsView(String empresaId) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _getAllLeadsStream(empresaId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _buildShimmerEffect(); // Exibe o Shimmer enquanto carrega
        }

        if (snapshot.hasError) {
          return SliverToBoxAdapter(
            child: Center(
              child: Text('Erro ao carregar os leads: ${snapshot.error}'),
            ),
          );
        }

        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return SliverToBoxAdapter(
            child: Center(
              child: Text(
                'Nenhum lead disponível',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            ),
          );
        }

        final allLeads = snapshot.data!;
        final filteredLeads = allLeads.where((leadData) {
          final data = leadData as Map<String, dynamic>;
          final status = data['status'] ?? 'Aguardando';
          final nome = data['nome']?.toLowerCase() ?? '';

          return (selectedStatus == null ||
                  selectedStatus == 'Sem Filtros' ||
                  status == selectedStatus) &&
              (selectedCampaignId == null ||
                  leadData['campaignId'] == selectedCampaignId) &&
              nome.contains(_searchQuery);
        }).toList();

        if (filteredLeads.isEmpty) {
          return SliverToBoxAdapter(
            child: Center(
              child: Text(
                'Nenhum lead encontrado para a pesquisa atual',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            ),
          );
        }

        return SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final leadData = filteredLeads[index];
              return _buildLeadItem(leadData);
            },
            childCount: filteredLeads.length,
          ),
        );
      },
    );
  }

  Widget _buildLeadItem(Map<String, dynamic> leadData) {
    final data = leadData;
    final status = data['status'] ?? 'Aguardando';
    final timestamp = leadData['timestamp'] ?? Timestamp.now();
    final nome = leadData['nome'] ?? 'Nome não disponível';

    return LeadCard(
      leadData: {
        ...leadData,
        'status': status,
        'timestamp': timestamp,
        'nome': nome,
      },
      onTap: (data) => _showLeadDetails(
        context,
        data,
        (newStatus) {
          setState(() {
            leadData['status'] = newStatus;
          });
        },
      ),
      onStatusChanged: (newStatus) {
        setState(() {
          leadData['status'] = newStatus;
        });
      },
      statusColor: _getStatusColor(status),
    );
  }

  int _compareStatus(String status1, String status2) {
    const order = ['Aguardando', 'Atendendo', 'Venda', 'Recusado'];
    return order.indexOf(status1).compareTo(order.indexOf(status2));
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'aguardando':
        return Colors.grey;
      case 'atendendo':
        return Colors.blue;
      case 'venda':
        return Colors.green;
      case 'recusado':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  void _showStatusSelectionDialog(
    BuildContext context,
    String leadId,
    String empresaId,
    String campaignId,
    Function(String) onStatusChanged,
  ) {
    final statusOptions = ['Aguardando', 'Atendendo', 'Venda', 'Recusado'];

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
          backgroundColor: Theme.of(context).colorScheme.background,
          title: Text(
            'Selecionar Status',
            style: TextStyle(
              fontFamily: 'Poppins',
              fontWeight: FontWeight.w600,
              fontSize: 18,
              color: Theme.of(context).colorScheme.onSecondary,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: statusOptions.map((status) {
              return ListTile(
                title: Text(
                  status,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontWeight: FontWeight.w500,
                    fontSize: 16,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                ),
                leading: CircleAvatar(
                  backgroundColor: _getStatusColor(status),
                ),
                onTap: () {
                  onStatusChanged(status);
                  Navigator.of(context).pop(); // Fecha o diálogo
                },
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _buildStatusOption(BuildContext context, String status, String leadId,
      String empresaId, String campanhaId) {
    return ListTile(
      title: Text(
        status,
        style: TextStyle(
          fontFamily: 'Poppins',
          fontWeight: FontWeight.w500,
          fontSize: 16,
          color: Theme.of(context).colorScheme.onSecondary,
        ),
      ),
      leading: CircleAvatar(
        backgroundColor: _getStatusColor(status),
      ),
      onTap: () {
        FirebaseFirestore.instance
            .collection('empresas')
            .doc(empresaId)
            .collection('campanhas')
            .doc(campanhaId)
            .collection('leads')
            .doc(leadId)
            .update({'status': status});
        Navigator.of(context).pop(); // Fecha o diálogo após a atualização
      },
    );
  }
}
