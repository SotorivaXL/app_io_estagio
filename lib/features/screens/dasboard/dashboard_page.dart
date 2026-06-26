import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_io/auth/providers/auth_provider.dart' as app_provider;
import 'package:app_io/features/screens/configurations/configurations.dart';
import 'package:app_io/util/CustomWidgets/ConnectivityBanner/connectivity_banner.dart';
import 'package:app_io/util/CustomWidgets/CustomDropDown/custom_dropDown.dart';
import 'package:app_io/util/services/company_context_service.dart';
import 'package:app_io/util/utils.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_datepicker/datepicker.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    this.onOpenSettings,
  });

  final VoidCallback? onOpenSettings;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  static const String _metaInsightsUrl =
      'https://us-central1-app-io-1c16f.cloudfunctions.net/getCompanyMetaInsightsHttp';

  final DateRangePickerController _datePickerController =
      DateRangePickerController();
  final GlobalKey _metricCardsKey = GlobalKey();
  final GlobalKey _reachSpendChartKey = GlobalKey();
  final GlobalKey _performanceChartKey = GlobalKey();

  Timer? _autoRefreshTimer;

  String? _companyId;
  bool _isExpanded = false;
  bool _isLoading = true;
  bool _isFiltering = false;
  bool _isExportingPdf = false;
  bool _hasMetaConnection = false;
  bool _isCompanyAccount = false;

  DateTime? startDate;
  DateTime? endDate;

  String? selectedCampaignId;
  String? selectedGrupoAnuncioId;

  List<Map<String, dynamic>> campaignsList = [];
  List<Map<String, dynamic>> gruposAnunciosList = [];
  List<Map<String, dynamic>> _dailyInsights = [];
  Map<String, dynamic> initialInsightsData = {};

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    endDate = DateTime(now.year, now.month, now.day);
    startDate = endDate!.subtract(const Duration(days: 29));
    _initializeDashboard();
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _initializeDashboard() async {
    try {
      final authProvider =
          Provider.of<app_provider.AuthProvider>(context, listen: false);
      final contextData =
          await CompanyContextService.resolveCurrentCompany(authProvider.user);

      _companyId = contextData.companyId;
      _isCompanyAccount = contextData.isCompanyAccount;

      await _loadMetaIntegration();
      _startAutoRefresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      _handleApiError(e);
    }
  }

  Future<void> _loadMetaIntegration() async {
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

      final integrationData = integrationDoc.data() ?? {};
      final provider = integrationData['provider']?.toString() ?? '';
      final isLegacyDemo =
          provider == 'meta_demo' || integrationData['demoMode'] == true;
      final status = isLegacyDemo
          ? 'nao_conectado'
          : integrationData['status']?.toString() ?? '';
      final selectedAccounts = isLegacyDemo
          ? <String>[]
          : List<String>.from(integrationData['selectedAdAccountIds'] ?? []);

      final campaignsSnapshot = await FirebaseFirestore.instance
          .collection('empresas')
          .doc(_companyId)
          .collection('integracoes')
          .doc('meta')
          .collection('campanhas')
          .orderBy('name')
          .get();

      final adsetsSnapshot = await FirebaseFirestore.instance
          .collection('empresas')
          .doc(_companyId)
          .collection('integracoes')
          .doc('meta')
          .collection('gruposAnuncio')
          .orderBy('name')
          .get();

      final filteredCampaigns = campaignsSnapshot.docs
          .map((doc) => {
                'id': doc.id,
                'name': doc.data()['name'] ?? 'Campanha sem nome',
                'adAccountId': doc.data()['adAccountId']?.toString() ?? '',
              })
          .where((item) {
        if (selectedAccounts.isEmpty) {
          return true;
        }
        return selectedAccounts.contains(item['adAccountId']);
      }).toList();

      final filteredAdsets = adsetsSnapshot.docs
          .map((doc) => {
                'id': doc.id,
                'name': doc.data()['name'] ?? 'Grupo sem nome',
                'campaignId': doc.data()['campaignId']?.toString() ?? '',
              })
          .toList();

      final hasMetaConnection =
          status == 'connected' && selectedAccounts.isNotEmpty;

      if (!mounted) return;

      setState(() {
        _hasMetaConnection = hasMetaConnection;
        campaignsList = filteredCampaigns;
        gruposAnunciosList = filteredAdsets;
      });

      if (_hasMetaConnection) {
        await _fetchLatestInsights();
      } else {
        final zeroData = _buildZeroInsightsData();
        setState(() {
          initialInsightsData = zeroData;
          _dailyInsights = _buildFallbackDailyInsights(
            insights: zeroData,
            startDateString:
                DateFormat('yyyy-MM-dd').format(startDate ?? DateTime.now()),
            endDateString:
                DateFormat('yyyy-MM-dd').format(endDate ?? DateTime.now()),
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      _handleApiError('Erro ao carregar integração da Meta: $e');
    }
  }

  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (mounted && !_isFiltering && !_isExportingPdf && _hasMetaConnection) {
        _fetchLatestInsights();
      }
    });
  }

  Future<void> _fetchLatestInsights() async {
    if (!_hasMetaConnection || _companyId == null) {
      return;
    }

    try {
      setState(() {
        _isLoading = true;
      });

      final effectiveStartDate =
          DateFormat('yyyy-MM-dd').format(startDate ?? DateTime.now());
      final effectiveEndDate =
          DateFormat('yyyy-MM-dd').format(endDate ?? DateTime.now());

      final insightsPayload = await _fetchCompanyMetaInsights(
        startDate: effectiveStartDate,
        endDate: effectiveEndDate,
      );

      if (!mounted) return;

      setState(() {
        initialInsightsData = insightsPayload.insights;
        _dailyInsights = insightsPayload.dailyInsights;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      _handleApiError(e);
    }
  }

  Future<_DashboardInsightsPayload> _fetchCompanyMetaInsights({
    required String startDate,
    required String endDate,
    String? level,
    String? entityId,
  }) async {
    if (_companyId == null) {
      throw Exception('Empresa não identificada.');
    }

    final firebaseUser = FirebaseAuth.instance.currentUser;
    if (firebaseUser == null) {
      throw Exception('Sua sessão expirou. Entre novamente no aplicativo.');
    }

    await firebaseUser.getIdToken(true);

    final payload = <String, dynamic>{
      'empresaId': _companyId,
      'startDate': startDate,
      'endDate': endDate,
    };

    if (level != null && entityId != null) {
      payload['level'] = level;
      payload['entityId'] = entityId;
    }

    debugPrint('[Meta][Dashboard] Buscando insights: ${jsonEncode(payload)}');

    final response = await http.post(
      Uri.parse(_metaInsightsUrl),
      headers: const {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );

    debugPrint('[Meta][Dashboard] Status HTTP: ${response.statusCode}');
    debugPrint('[Meta][Dashboard] Resposta: ${response.body}');

    final decodedBody = jsonDecode(response.body);
    if (decodedBody is! Map<String, dynamic>) {
      throw Exception('Resposta inválida ao buscar insights da Meta.');
    }

    final data = Map<String, dynamic>.from(decodedBody);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data['message']?.toString() ??
            'Falha HTTP ${response.statusCode} ao buscar insights.',
      );
    }

    if (data['status'] != 'success') {
      throw Exception(data['message'] ?? 'Falha ao buscar insights.');
    }

    final insights = _normalizeInsights(
      Map<String, dynamic>.from(data['insights'] ?? {}),
    );
    final dailyInsights = _normalizeDailyInsights(
      data['dailyInsights'],
      startDateString: startDate,
      endDateString: endDate,
      fallbackInsights: insights,
    );

    return _DashboardInsightsPayload(
      insights: insights,
      dailyInsights: dailyInsights,
    );
  }

  Map<String, dynamic> _normalizeInsights(Map<String, dynamic> insights) {
    final normalized = Map<String, dynamic>.from(insights);

    if (normalized.containsKey('conversions') &&
        !normalized.containsKey('CompleteRegistration')) {
      normalized['CompleteRegistration'] = normalized['conversions'];
    }

    if (normalized.containsKey('cost_per_conversion') &&
        !normalized.containsKey('cost_per_result')) {
      normalized['cost_per_result'] = normalized['cost_per_conversion'];
    }

    final spend = _parseToDouble(normalized['spend']);
    final reach = _parseToDouble(normalized['reach']);
    final linkClicks = _parseToDouble(normalized['inline_link_clicks']);
    final totalResults = _parseToDouble(
      normalized['CompleteRegistration'] ?? normalized['conversions'],
    );

    normalized['cpm'] = reach > 0 ? (spend / reach) * 1000 : 0.0;
    normalized['cost_per_inline_link_click'] =
        linkClicks > 0 ? spend / linkClicks : 0.0;
    normalized['cost_per_result'] =
        totalResults > 0 ? spend / totalResults : 0.0;

    if (!normalized.containsKey('CompleteRegistration')) {
      normalized['CompleteRegistration'] = totalResults;
    }

    return normalized;
  }

  List<Map<String, dynamic>> _normalizeDailyInsights(
    dynamic rawDailyInsights, {
    required String startDateString,
    required String endDateString,
    required Map<String, dynamic> fallbackInsights,
  }) {
    if (rawDailyInsights is List && rawDailyInsights.isNotEmpty) {
      final normalizedList = rawDailyInsights
          .whereType<Map>()
          .map(
            (item) => _normalizeInsights(
              Map<String, dynamic>.from(item),
            ),
          )
          .toList();

      normalizedList.sort((left, right) {
        final leftDate = left['date_start']?.toString() ?? '';
        final rightDate = right['date_start']?.toString() ?? '';
        return leftDate.compareTo(rightDate);
      });

      return normalizedList;
    }

    return _buildFallbackDailyInsights(
      insights: fallbackInsights,
      startDateString: startDateString,
      endDateString: endDateString,
    );
  }

  List<Map<String, dynamic>> _buildFallbackDailyInsights({
    required Map<String, dynamic> insights,
    required String startDateString,
    required String endDateString,
  }) {
    return [
      {
        ..._normalizeInsights(Map<String, dynamic>.from(insights)),
        'date_start': endDateString,
        'date_stop': endDateString,
      }
    ];
  }

  Map<String, dynamic> _buildZeroInsightsData() {
    return {
      'reach': 0,
      'spend': 0,
      'CompleteRegistration': 0,
      'cost_per_result': 0,
      'impressions': 0,
      'cpm': 0,
      'inline_link_clicks': 0,
      'cost_per_inline_link_click': 0,
      'clicks': 0,
    };
  }

  double _parseToDouble(dynamic value) {
    if (value is String) {
      return double.tryParse(value) ?? 0.0;
    }
    if (value is num) {
      return value.toDouble();
    }
    return 0.0;
  }

  void _openDateRangePicker() {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        final baseTheme = Theme.of(context);
        final colorScheme = baseTheme.colorScheme;
        final pickerBackground = colorScheme.secondary;
        final pickerTextColor = colorScheme.onSecondary;
        final pickerMutedTextColor = pickerTextColor.withValues(alpha: 0.45);
        const pickerSelectedTextColor = Colors.white;
        final pickerTextStyle = TextStyle(
          color: pickerTextColor,
          fontFamily: 'Poppins',
          fontSize: 12,
          fontWeight: FontWeight.w600,
        );

        return Theme(
          data: baseTheme.copyWith(
            colorScheme: colorScheme.copyWith(
              surface: pickerBackground,
              onSurface: pickerTextColor,
            ),
          ),
          child: AlertDialog(
            backgroundColor: pickerBackground,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: Text(
              'Selecione o intervalo de datas',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: pickerTextColor,
                fontFamily: 'Poppins',
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            content: SizedBox(
              width: 400,
              height: 350,
              child: SfDateRangePicker(
                maxDate: DateTime.now(),
                controller: _datePickerController,
                backgroundColor: pickerBackground,
                view: DateRangePickerView.month,
                selectionMode: DateRangePickerSelectionMode.range,
                showActionButtons: false,
                initialSelectedRange: startDate != null && endDate != null
                    ? PickerDateRange(startDate, endDate)
                    : null,
                headerStyle: DateRangePickerHeaderStyle(
                  backgroundColor: pickerBackground,
                  textAlign: TextAlign.center,
                  textStyle: TextStyle(
                    color: pickerTextColor,
                    fontFamily: 'Poppins',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                monthViewSettings: DateRangePickerMonthViewSettings(
                  viewHeaderStyle: DateRangePickerViewHeaderStyle(
                    backgroundColor: pickerBackground,
                    textStyle: pickerTextStyle.copyWith(fontSize: 11),
                  ),
                ),
                monthCellStyle: DateRangePickerMonthCellStyle(
                  textStyle: pickerTextStyle,
                  todayTextStyle: pickerTextStyle.copyWith(
                    color: colorScheme.tertiary,
                  ),
                  weekendTextStyle: pickerTextStyle,
                  leadingDatesTextStyle: pickerTextStyle.copyWith(
                    color: pickerMutedTextColor,
                  ),
                  trailingDatesTextStyle: pickerTextStyle.copyWith(
                    color: pickerMutedTextColor,
                  ),
                  disabledDatesTextStyle: pickerTextStyle.copyWith(
                    color: pickerMutedTextColor,
                  ),
                ),
                yearCellStyle: DateRangePickerYearCellStyle(
                  textStyle: pickerTextStyle,
                  todayTextStyle: pickerTextStyle.copyWith(
                    color: colorScheme.tertiary,
                  ),
                  leadingDatesTextStyle: pickerTextStyle.copyWith(
                    color: pickerMutedTextColor,
                  ),
                  disabledDatesTextStyle: pickerTextStyle.copyWith(
                    color: pickerMutedTextColor,
                  ),
                ),
                selectionTextStyle: pickerTextStyle.copyWith(
                  color: pickerSelectedTextColor,
                ),
                rangeTextStyle: pickerTextStyle,
                startRangeSelectionColor: colorScheme.primary,
                endRangeSelectionColor: colorScheme.primary,
                rangeSelectionColor:
                    colorScheme.tertiary.withValues(alpha: 0.3),
                todayHighlightColor: colorScheme.tertiary,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                  'Cancelar'.toUpperCase(),
                  style: TextStyle(
                    color: pickerTextColor,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  final selectedRange = _datePickerController.selectedRange;
                  if (selectedRange?.startDate != null &&
                      selectedRange?.endDate != null) {
                    setState(() {
                      startDate = selectedRange!.startDate;
                      endDate = selectedRange.endDate;
                    });
                  }
                  Navigator.pop(dialogContext);
                },
                child: Text(
                  'Ok'.toUpperCase(),
                  style: TextStyle(
                    color: pickerTextColor,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Map<String, dynamic>> _getAdsetsForSelectedCampaign() {
    if (selectedCampaignId == null || selectedCampaignId!.isEmpty) {
      return [];
    }

    return gruposAnunciosList
        .where((item) => item['campaignId'] == selectedCampaignId)
        .toList();
  }

  Future<void> _applyFilters() async {
    if (!_hasMetaConnection) {
      _handleApiError(
        'A empresa ainda não possui contas da Meta configuradas no dashboard.',
      );
      return;
    }

    if (startDate == null || endDate == null) {
      _handleApiError('Por favor, selecione um intervalo de datas.');
      return;
    }

    setState(() {
      _isFiltering = true;
    });

    try {
      final dataInicial = DateFormat('yyyy-MM-dd').format(startDate!);
      final dataFinal = DateFormat('yyyy-MM-dd').format(endDate!);

      _DashboardInsightsPayload insightsPayload;

      if (selectedGrupoAnuncioId != null &&
          selectedGrupoAnuncioId!.isNotEmpty) {
        insightsPayload = await _fetchCompanyMetaInsights(
          startDate: dataInicial,
          endDate: dataFinal,
          level: 'adset',
          entityId: selectedGrupoAnuncioId!,
        );
      } else if (selectedCampaignId != null && selectedCampaignId!.isNotEmpty) {
        insightsPayload = await _fetchCompanyMetaInsights(
          startDate: dataInicial,
          endDate: dataFinal,
          level: 'campaign',
          entityId: selectedCampaignId!,
        );
      } else {
        insightsPayload = await _fetchCompanyMetaInsights(
          startDate: dataInicial,
          endDate: dataFinal,
        );
      }

      if (!mounted) return;

      setState(() {
        initialInsightsData = insightsPayload.insights;
        _dailyInsights = insightsPayload.dailyInsights;
      });
    } catch (e) {
      _handleApiError(e);
    } finally {
      if (mounted) {
        setState(() {
          _isFiltering = false;
        });
      }
    }
  }

  String _formatNumber(double value) {
    return NumberFormat('#,##0', 'pt_BR').format(value);
  }

  String _formatCurrency(double value) {
    return NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$').format(value);
  }

  String _formatCompactNumber(double value) {
    return NumberFormat.compact(locale: 'pt_BR').format(value);
  }

  String _formatCompactCurrency(double value) {
    if (value < 1000) {
      return _formatCurrency(value);
    }

    final compactValue = NumberFormat.compact(locale: 'pt_BR').format(value);
    return 'R\$ $compactValue';
  }

  String _formatMetricValue(String key, dynamic value) {
    final numericValue = _parseToDouble(value);
    if (key == 'spend' ||
        key == 'cpm' ||
        key == 'cost_per_inline_link_click' ||
        key == 'cpc' ||
        key == 'cost_per_result') {
      return _formatCurrency(numericValue);
    }
    return _formatNumber(numericValue);
  }

  String _getCampaignNameById(String? campaignId) {
    if (campaignId == null || campaignId.isEmpty) {
      return 'Todas as campanhas';
    }

    final campaign = campaignsList.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id'] == campaignId,
          orElse: () => null,
        );
    return campaign?['name']?.toString() ?? 'Campanha selecionada';
  }

  String _getAdsetNameById(String? adsetId) {
    if (adsetId == null || adsetId.isEmpty) {
      return 'Todos os grupos';
    }

    final adset = gruposAnunciosList.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id'] == adsetId,
          orElse: () => null,
        );
    return adset?['name']?.toString() ?? 'Grupo selecionado';
  }

  String _buildPeriodLabel() {
    if (startDate == null || endDate == null) {
      return 'Período não definido';
    }

    return '${DateFormat('dd/MM/yyyy').format(startDate!)} - ${DateFormat('dd/MM/yyyy').format(endDate!)}';
  }

  String _buildFilterSummary() {
    final parts = <String>[
      _buildPeriodLabel(),
      _getCampaignNameById(selectedCampaignId),
    ];

    if (selectedGrupoAnuncioId != null && selectedGrupoAnuncioId!.isNotEmpty) {
      parts.add(_getAdsetNameById(selectedGrupoAnuncioId));
    }

    return parts.join('  |  ');
  }

  List<_DailyInsightPoint> _buildDailyChartPoints() {
    return _dailyInsights
        .map((item) => _DailyInsightPoint.fromMap(item, _parseToDouble))
        .where((point) => point.date != null)
        .toList()
      ..sort((left, right) => left.date!.compareTo(right.date!));
  }

  double _calculateYAxisInterval(double maxY) {
    if (maxY <= 0) {
      return 1;
    }

    final roughStep = maxY / 4;
    final magnitude = math.pow(10, math.max(0, roughStep.log10.floor()));
    final normalized = roughStep / magnitude;

    double niceStep;
    if (normalized <= 1) {
      niceStep = 1;
    } else if (normalized <= 2) {
      niceStep = 2;
    } else if (normalized <= 5) {
      niceStep = 5;
    } else {
      niceStep = 10;
    }

    return (niceStep * magnitude).toDouble();
  }

  int _calculateBottomTitleStep(int length) {
    if (length <= 7) {
      return 1;
    }
    return (length / 6).ceil();
  }

  Color _primaryChartColor() => Theme.of(context).colorScheme.tertiary;

  Color _secondaryChartColor() => const Color(0xFF34A0FF);

  Widget _buildLegendItem({
    required Color color,
    required String label,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Theme.of(context).colorScheme.onSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildChartEmptyState(String message) {
    return SizedBox(
      height: 280,
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: Theme.of(context).colorScheme.onSecondary.withOpacity(0.75),
          ),
        ),
      ),
    );
  }

  Widget _buildReachVsSpendChart() {
    final points = _buildDailyChartPoints();
    if (points.isEmpty) {
      return _buildChartEmptyState(
        'Ainda não há série diária suficiente para montar este gráfico.',
      );
    }

    final maxReach = points.fold<double>(
      0,
      (previousValue, point) => math.max(previousValue, point.reach),
    );
    final maxSpend = points.fold<double>(
      0,
      (previousValue, point) => math.max(previousValue, point.spend),
    );

    final safeReachBase = maxReach > 0 ? maxReach : 1;
    final spendScaleFactor = maxSpend > 0 ? safeReachBase / maxSpend : 1;
    final maxY = math.max(
          safeReachBase,
          maxSpend > 0 ? maxSpend * spendScaleFactor : 0,
        ) *
        1.25;
    final yInterval = _calculateYAxisInterval(maxY);
    final bottomStep = _calculateBottomTitleStep(points.length);

    return SizedBox(
      height: 300,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: math.max(0, points.length - 1).toDouble(),
          minY: 0,
          maxY: math.max(1, maxY),
          gridData: FlGridData(
            show: true,
            horizontalInterval: yInterval,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (value) => FlLine(
              color:
                  Theme.of(context).colorScheme.onSecondary.withOpacity(0.08),
              strokeWidth: 1,
            ),
          ),
          borderData: FlBorderData(
            show: true,
            border: Border(
              left: BorderSide(
                color:
                    Theme.of(context).colorScheme.onSecondary.withOpacity(0.12),
              ),
              bottom: BorderSide(
                color:
                    Theme.of(context).colorScheme.onSecondary.withOpacity(0.12),
              ),
              right: BorderSide(
                color:
                    Theme.of(context).colorScheme.onSecondary.withOpacity(0.12),
              ),
              top: BorderSide.none,
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            leftTitles: AxisTitles(
              axisNameWidget: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Alcance',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                ),
              ),
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 50,
                interval: yInterval,
                getTitlesWidget: (value, meta) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    _formatCompactNumber(value),
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 10,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
              ),
            ),
            rightTitles: AxisTitles(
              axisNameWidget: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Investimento',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSecondary,
                  ),
                ),
              ),
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 64,
                interval: yInterval,
                getTitlesWidget: (value, meta) => Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    _formatCompactCurrency(
                      spendScaleFactor == 0 ? 0 : value / spendScaleFactor,
                    ),
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 10,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                interval: 1,
                getTitlesWidget: (value, meta) {
                  final index = value.toInt();
                  if (index < 0 ||
                      index >= points.length ||
                      index % bottomStep != 0) {
                    return const SizedBox.shrink();
                  }

                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      DateFormat('dd/MM').format(points[index].date!),
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 10,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            handleBuiltInTouches: true,
            touchTooltipData: LineTouchTooltipData(
              tooltipBorderRadius: BorderRadius.circular(14),
              tooltipPadding: const EdgeInsets.all(10),
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (spots) {
                return spots.map((spot) {
                  final point = points[spot.x.toInt()];
                  final title = DateFormat('dd/MM').format(point.date!);
                  final isReachLine = spot.barIndex == 0;
                  final valueText = isReachLine
                      ? 'Alcance: ${_formatNumber(point.reach)}'
                      : 'Gasto: ${_formatCurrency(point.spend)}';

                  return LineTooltipItem(
                    '$title\n$valueText',
                    TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isReachLine
                          ? _primaryChartColor()
                          : _secondaryChartColor(),
                    ),
                  );
                }).toList();
              },
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              isCurved: true,
              isStrokeCapRound: true,
              color: _primaryChartColor(),
              barWidth: 3.5,
              dotData: FlDotData(show: points.length <= 10),
              belowBarData: BarAreaData(
                show: true,
                color: _primaryChartColor().withOpacity(0.12),
              ),
              spots: [
                for (var index = 0; index < points.length; index++)
                  FlSpot(index.toDouble(), points[index].reach),
              ],
            ),
            LineChartBarData(
              isCurved: true,
              isStrokeCapRound: true,
              color: _secondaryChartColor(),
              barWidth: 3.5,
              dotData: FlDotData(show: points.length <= 10),
              spots: [
                for (var index = 0; index < points.length; index++)
                  FlSpot(
                    index.toDouble(),
                    points[index].spend * spendScaleFactor,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClicksVsResultsChart() {
    final points = _buildDailyChartPoints();
    if (points.isEmpty) {
      return _buildChartEmptyState(
        'Ainda não há série diária suficiente para montar este gráfico.',
      );
    }

    final maxValue = points.fold<double>(
      0,
      (previousValue, point) => math.max(
        previousValue,
        math.max(point.linkClicks, point.results),
      ),
    );
    final maxY = math.max(1.0, maxValue * 1.3).toDouble();
    final yInterval = _calculateYAxisInterval(maxY);
    final bottomStep = _calculateBottomTitleStep(points.length);

    return SizedBox(
      height: 300,
      child: BarChart(
        BarChartData(
          minY: 0,
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          groupsSpace: 12,
          gridData: FlGridData(
            show: true,
            horizontalInterval: yInterval,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (value) => FlLine(
              color:
                  Theme.of(context).colorScheme.onSecondary.withOpacity(0.08),
              strokeWidth: 1,
            ),
          ),
          borderData: FlBorderData(
            show: true,
            border: Border(
              left: BorderSide(
                color:
                    Theme.of(context).colorScheme.onSecondary.withOpacity(0.12),
              ),
              bottom: BorderSide(
                color:
                    Theme.of(context).colorScheme.onSecondary.withOpacity(0.12),
              ),
              right: BorderSide.none,
              top: BorderSide.none,
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 42,
                interval: yInterval,
                getTitlesWidget: (value, meta) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    _formatCompactNumber(value),
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 10,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                interval: 1,
                getTitlesWidget: (value, meta) {
                  final index = value.toInt();
                  if (index < 0 ||
                      index >= points.length ||
                      index % bottomStep != 0) {
                    return const SizedBox.shrink();
                  }

                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      DateFormat('dd/MM').format(points[index].date!),
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 10,
                        color: Theme.of(context).colorScheme.onSecondary,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            enabled: true,
            touchTooltipData: BarTouchTooltipData(
              tooltipBorderRadius: BorderRadius.circular(14),
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItem: (group, groupIndex, rod, rodIndex) {
                final point = points[group.x.toInt()];
                final isClickRod = rodIndex == 0;
                final valueText = isClickRod
                    ? 'Cliques: ${_formatNumber(point.linkClicks)}'
                    : 'Resultados: ${_formatNumber(point.results)}';
                return BarTooltipItem(
                  '${DateFormat('dd/MM').format(point.date!)}\n$valueText',
                  TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isClickRod
                        ? _primaryChartColor()
                        : _secondaryChartColor(),
                  ),
                );
              },
            ),
          ),
          barGroups: [
            for (var index = 0; index < points.length; index++)
              BarChartGroupData(
                x: index,
                barsSpace: 6,
                barRods: [
                  BarChartRodData(
                    toY: points[index].linkClicks,
                    width: 10,
                    color: _primaryChartColor(),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  BarChartRodData(
                    toY: points[index].results,
                    width: 10,
                    color: _secondaryChartColor(),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildInsightHeader() {
    final isBusy = _isLoading || _isFiltering || _isExportingPdf;
    final summaryStyle = TextStyle(
      fontFamily: 'Poppins',
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: Theme.of(context).colorScheme.onSecondary.withOpacity(0.8),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 760;

        final summaryBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Visão geral do desempenho',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onBackground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _buildFilterSummary(),
              style: summaryStyle,
            ),
          ],
        );

        final exportButton = ElevatedButton.icon(
          onPressed: isBusy ? null : _exportDashboardPdf,
          icon: _isExportingPdf
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Theme.of(context).colorScheme.outline,
                    ),
                  ),
                )
              : const Icon(Icons.picture_as_pdf_rounded, size: 20),
          label: Text(
            _isExportingPdf ? 'Gerando PDF...' : 'Exportar PDF',
            style: const TextStyle(
              fontFamily: 'Poppins',
              fontWeight: FontWeight.w600,
            ),
          ),
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            backgroundColor: Theme.of(context).colorScheme.tertiary,
            foregroundColor: Theme.of(context).colorScheme.outline,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );

        if (isCompact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              summaryBlock,
              const SizedBox(height: 16),
              exportButton,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: summaryBlock),
            const SizedBox(width: 16),
            exportButton,
          ],
        );
      },
    );
  }

  Widget _buildChartsSection() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 1080;
        final reachChartCard = _buildChartCard(
          repaintKey: _reachSpendChartKey,
          title: 'Alcance x Investimento por dia',
          subtitle:
              'Compara a evolução diária do alcance com o valor investido no mesmo período.',
          legends: [
            _buildLegendItem(
              color: _primaryChartColor(),
              label: 'Alcance',
            ),
            _buildLegendItem(
              color: _secondaryChartColor(),
              label: 'Valor gasto',
            ),
          ],
          child: _buildReachVsSpendChart(),
        );
        final performanceChartCard = _buildChartCard(
          repaintKey: _performanceChartKey,
          title: 'Cliques x Resultados por dia',
          subtitle:
              'Mostra a relação entre interesse gerado e conversões ao longo do período filtrado.',
          legends: [
            _buildLegendItem(
              color: _primaryChartColor(),
              label: 'Cliques no link',
            ),
            _buildLegendItem(
              color: _secondaryChartColor(),
              label: 'Resultados',
            ),
          ],
          child: _buildClicksVsResultsChart(),
        );

        if (isDesktop) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: reachChartCard),
              const SizedBox(width: 20),
              Expanded(child: performanceChartCard),
            ],
          );
        }

        return Column(
          children: [
            reachChartCard,
            const SizedBox(height: 20),
            performanceChartCard,
          ],
        );
      },
    );
  }

  Widget _buildChartCard({
    required GlobalKey repaintKey,
    required String title,
    required String subtitle,
    required List<Widget> legends,
    required Widget child,
  }) {
    return RepaintBoundary(
      key: repaintKey,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.secondary,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Theme.of(context).colorScheme.tertiary.withOpacity(0.12),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onBackground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color:
                    Theme.of(context).colorScheme.onSecondary.withOpacity(0.78),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 14,
              runSpacing: 8,
              children: legends,
            ),
            const SizedBox(height: 18),
            child,
          ],
        ),
      ),
    );
  }

  Future<Uint8List> _captureWidgetImage(GlobalKey key) async {
    final boundary =
        key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      throw Exception('Não foi possível preparar a área do relatório.');
    }

    if (boundary.debugNeedsPaint) {
      await Future.delayed(const Duration(milliseconds: 60));
      return _captureWidgetImage(key);
    }

    final image = await boundary.toImage(pixelRatio: 3);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);

    if (byteData == null) {
      throw Exception('Falha ao capturar a imagem do relatório.');
    }

    return byteData.buffer.asUint8List();
  }

  Future<void> _exportDashboardPdf() async {
    if (_isExportingPdf) {
      return;
    }

    setState(() {
      _isExportingPdf = true;
    });

    try {
      await Future.delayed(const Duration(milliseconds: 120));

      final cardsImage = await _captureWidgetImage(_metricCardsKey);
      final reachSpendImage = await _captureWidgetImage(_reachSpendChartKey);
      final performanceImage = await _captureWidgetImage(_performanceChartKey);

      final pdf = pw.Document();
      final createdAt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
      final metricsForSummary = [
        _PdfSummaryMetric(
          title: 'Alcance',
          value: _formatMetricValue('reach', initialInsightsData['reach']),
        ),
        _PdfSummaryMetric(
          title: 'Valor gasto',
          value: _formatMetricValue('spend', initialInsightsData['spend']),
        ),
        _PdfSummaryMetric(
          title: 'Resultados',
          value: _formatMetricValue(
            'CompleteRegistration',
            initialInsightsData['CompleteRegistration'],
          ),
        ),
        _PdfSummaryMetric(
          title: 'Cliques no link',
          value: _formatMetricValue(
            'inline_link_clicks',
            initialInsightsData['inline_link_clicks'],
          ),
        ),
      ];

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              _buildPdfHeaderSection(createdAt),
              pw.SizedBox(height: 18),
              pw.Wrap(
                spacing: 12,
                runSpacing: 12,
                children: metricsForSummary
                    .map((metric) => _buildPdfStatCard(metric))
                    .toList(),
              ),
              pw.SizedBox(height: 18),
              _buildPdfImageSection(
                title: 'Indicadores principais',
                subtitle:
                    'Cards com as métricas consolidadas do período filtrado.',
                imageBytes: cardsImage,
                imageHeight: 150,
              ),
              pw.SizedBox(height: 16),
              _buildPdfImageSection(
                title: 'Alcance x Investimento por dia',
                subtitle:
                    'Comparativo diário entre o alcance das campanhas e o valor investido.',
                imageBytes: reachSpendImage,
                imageHeight: 220,
              ),
            ],
          ),
        ),
      );

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              _buildPdfHeaderSection(createdAt, compact: true),
              pw.SizedBox(height: 20),
              _buildPdfImageSection(
                title: 'Cliques x Resultados por dia',
                subtitle:
                    'Evolução do interesse gerado e das conversões ao longo do período.',
                imageBytes: performanceImage,
                imageHeight: 320,
              ),
            ],
          ),
        ),
      );

      final directory = await getApplicationDocumentsDirectory();
      final reportsDirectory = Directory(
        '${directory.path}${Platform.pathSeparator}relatorios',
      );

      if (!await reportsDirectory.exists()) {
        await reportsDirectory.create(recursive: true);
      }

      final fileName =
          'relatorio_dashboard_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf';
      final file = File(
        '${reportsDirectory.path}${Platform.pathSeparator}$fileName',
      );

      await file.writeAsBytes(await pdf.save(), flush: true);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('PDF salvo em ${file.path}'),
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
      _handleApiError('Não foi possível exportar o PDF: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isExportingPdf = false;
        });
      }
    }
  }

  pw.Widget _buildPdfTag(String title, String value) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#1E3554'),
        borderRadius: pw.BorderRadius.circular(999),
      ),
      child: pw.RichText(
        text: pw.TextSpan(
          children: [
            pw.TextSpan(
              text: '$title: ',
              style: pw.TextStyle(
                color: PdfColors.white,
                fontWeight: pw.FontWeight.bold,
                fontSize: 10,
              ),
            ),
            pw.TextSpan(
              text: value,
              style: const pw.TextStyle(
                color: PdfColors.white,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  pw.Widget _buildPdfHeaderSection(String createdAt, {bool compact = false}) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(20),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#132238'),
        borderRadius: pw.BorderRadius.circular(16),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'Relatório da Dashboard',
            style: pw.TextStyle(
              color: PdfColors.white,
              fontSize: compact ? 20 : 22,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Resumo gerado a partir dos filtros atualmente aplicados no aplicativo.',
            style: const pw.TextStyle(
              color: PdfColors.white,
              fontSize: 11,
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildPdfTag('Período', _buildPeriodLabel()),
              _buildPdfTag(
                'Campanha',
                _getCampaignNameById(selectedCampaignId),
              ),
              _buildPdfTag(
                'Grupo',
                _getAdsetNameById(selectedGrupoAnuncioId),
              ),
              _buildPdfTag('Gerado em', createdAt),
            ],
          ),
        ],
      ),
    );
  }

  pw.Widget _buildPdfStatCard(_PdfSummaryMetric metric) {
    return pw.Container(
      width: 124,
      padding: const pw.EdgeInsets.all(12),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#F5F7FB'),
        borderRadius: pw.BorderRadius.circular(14),
        border: pw.Border.all(color: PdfColor.fromHex('#D8E0EE')),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            metric.title,
            style: const pw.TextStyle(
              fontSize: 9,
              color: PdfColors.grey700,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            metric.value,
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromHex('#132238'),
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _buildPdfImageSection({
    required String title,
    required String subtitle,
    required Uint8List imageBytes,
    required double imageHeight,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(14),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        borderRadius: pw.BorderRadius.circular(16),
        border: pw.Border.all(color: PdfColor.fromHex('#D8E0EE')),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: pw.TextStyle(
              fontSize: 15,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromHex('#132238'),
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            subtitle,
            style: const pw.TextStyle(
              fontSize: 10,
              color: PdfColors.grey700,
            ),
          ),
          pw.SizedBox(height: 12),
          pw.SizedBox(
            height: imageHeight,
            child: pw.Center(
              child: pw.Image(
                pw.MemoryImage(imageBytes),
                fit: pw.BoxFit.contain,
                height: imageHeight,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1024;
    final content = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_hasMetaConnection) ...[
                  _buildEmptyState(),
                  const SizedBox(height: 20),
                ],
                _buildFilters(),
                const SizedBox(height: 22),
                _buildInsightHeader(),
                const SizedBox(height: 20),
                RepaintBoundary(
                  key: _metricCardsKey,
                  child: _buildMetricCards(),
                ),
                const SizedBox(height: 24),
                _buildChartsSection(),
                const SizedBox(height: 50),
              ],
            ),
          );

    return ConnectivityBanner(
      child: Scaffold(
        body: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 20, 10, 0),
          child: isDesktop
              ? Container(
                  constraints: const BoxConstraints(maxWidth: 1850),
                  padding: const EdgeInsets.symmetric(horizontal: 50),
                  child: content,
                )
              : content,
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondary,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Theme.of(context).colorScheme.tertiary.withOpacity(0.35),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline_rounded,
            color: Theme.of(context).colorScheme.tertiary,
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _isCompanyAccount
                  ? 'Esta empresa ainda não possui integração ativa com a Meta. Conecte a conta para atualizar as métricas automaticamente.'
                  : 'Esta empresa ainda não possui integração ativa com a Meta. Solicite a conexão à conta principal da empresa.',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
            ),
          ),
          if (_isCompanyAccount) ...[
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: () {
                if (widget.onOpenSettings != null) {
                  widget.onOpenSettings!();
                  return;
                }

                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SettingsPage(),
                  ),
                ).then((_) => _initializeDashboard());
              },
              icon: const Icon(Icons.login_rounded, size: 18),
              label: const Text('Conectar'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.tertiary,
                foregroundColor: Theme.of(context).colorScheme.outline,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final adsetsForSelectedCampaign = _getAdsetsForSelectedCampaign();

    final campaignOptions = [
      {'id': '', 'name': 'Limpar filtro', 'isError': true},
      ...campaignsList,
    ];

    final adsetOptions = [
      {'id': '', 'name': 'Limpar filtro', 'isError': true},
      ...adsetsForSelectedCampaign,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          decoration: BoxDecoration(
            color: _isExpanded
                ? Theme.of(context).colorScheme.background
                : Theme.of(context).colorScheme.secondary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsetsDirectional.fromSTEB(28, 0, 0, 0),
                initiallyExpanded: _isExpanded,
                onExpansionChanged: (expanded) {
                  setState(() {
                    _isExpanded = expanded;
                  });
                },
                trailing: const SizedBox.shrink(),
                backgroundColor: Colors.transparent,
                collapsedBackgroundColor: Colors.transparent,
                title: Center(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeInOut,
                    child: Icon(
                      Icons.filter_list,
                      size: _isExpanded ? 32.0 : 24.0,
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  ),
                ),
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _openDateRangePicker,
                      icon: Icon(
                        Icons.date_range,
                        color: Theme.of(context).colorScheme.tertiary,
                      ),
                      label: Text(
                        startDate != null && endDate != null
                            ? '${DateFormat('dd/MM/yyyy').format(startDate!)} - ${DateFormat('dd/MM/yyyy').format(endDate!)}'
                            : 'Selecione um intervalo de datas',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSecondary,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor:
                            Theme.of(context).colorScheme.secondary,
                        padding: const EdgeInsets.symmetric(
                          vertical: 12.0,
                          horizontal: 16.0,
                        ),
                        side: BorderSide.none,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 50,
                    child: CustomDropdown(
                      items: campaignOptions,
                      value: selectedCampaignId,
                      onChanged: (value) {
                        setState(() {
                          selectedCampaignId =
                              value?.isEmpty ?? true ? null : value;
                          selectedGrupoAnuncioId = null;
                        });
                      },
                      displayText: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Selecione a campanha';
                        }
                        final selectedItem = campaignOptions.firstWhere(
                          (item) => item['id'] == value,
                          orElse: () => {'name': 'Selecione a campanha'},
                        );
                        return selectedItem['name'].toString();
                      },
                    ),
                  ),
                  if (selectedCampaignId != null &&
                      adsetsForSelectedCampaign.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    SizedBox(
                      height: 50,
                      child: CustomDropdown(
                        items: adsetOptions,
                        value: selectedGrupoAnuncioId,
                        onChanged: (value) {
                          setState(() {
                            selectedGrupoAnuncioId =
                                value?.isEmpty ?? true ? null : value;
                          });
                        },
                        displayText: (value) {
                          if (value == null || value.isEmpty) {
                            return 'Selecione o grupo de anúncios';
                          }
                          final selectedItem = adsetOptions.firstWhere(
                            (item) => item['id'] == value,
                            orElse: () =>
                                {'name': 'Selecione o grupo de anúncios'},
                          );
                          return selectedItem['name'].toString();
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    icon: _isFiltering
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Theme.of(context).colorScheme.outline,
                              ),
                            ),
                          )
                        : Icon(
                            Icons.manage_search,
                            size: 22,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                    label: Text(
                      _isFiltering ? 'Filtrando...' : 'Filtrar',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                      backgroundColor: Theme.of(context).colorScheme.tertiary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(25),
                      ),
                    ),
                    onPressed: _isFiltering || !_hasMetaConnection
                        ? null
                        : _applyFilters,
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCards() {
    final metrics = [
      {
        'title': 'Alcance',
        'key': 'reach',
        'icon': FontAwesomeIcons.chartSimple,
      },
      {
        'title': 'Valor Gasto',
        'key': 'spend',
        'icon': FontAwesomeIcons.moneyBillTransfer,
      },
      {
        'title': 'Resultado',
        'key': 'CompleteRegistration',
        'icon': FontAwesomeIcons.filterCircleDollar,
      },
      {
        'title': 'Custo por Resultado',
        'key': 'cost_per_result',
        'icon': FontAwesomeIcons.moneyBillTrendUp,
      },
      {
        'title': 'Impressões',
        'key': 'impressions',
        'icon': FontAwesomeIcons.eye,
      },
      {
        'title': 'CPM',
        'key': 'cpm',
        'icon': FontAwesomeIcons.sackDollar,
      },
      {
        'title': 'Cliques no Link',
        'key': 'inline_link_clicks',
        'icon': FontAwesomeIcons.link,
      },
      {
        'title': 'Custo por Clique no Link',
        'key': 'cost_per_inline_link_click',
        'icon': FontAwesomeIcons.circleDollarToSlot,
      },
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        int columns = constraints.maxWidth ~/ 230;
        columns = columns > 0 ? columns : 1;
        final itemWidth = (constraints.maxWidth - (columns - 1) * 16) / columns;

        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: metrics.map((metric) {
            final key = metric['key'].toString();
            final value = _formatMetricValue(key, initialInsightsData[key]);

            return SizedBox(
              width: itemWidth,
              child: _buildMetricCard(
                metric['title'].toString(),
                value,
                metric['icon'],
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Widget _buildMetricCard(String title, String value, Object? iconData) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: Theme.of(context).colorScheme.secondary,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildMetricIcon(iconData),
            const SizedBox(height: 10),
            Text(
              title,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.onBackground,
                  ),
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
            ),
            const SizedBox(height: 10),
            Text(
              value,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.onBackground,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricIcon(Object? iconData) {
    final iconColor = Theme.of(context).colorScheme.tertiary;

    if (iconData is FaIconData) {
      return FaIcon(iconData, size: 32, color: iconColor);
    }

    if (iconData is IconData) {
      return Icon(iconData, size: 32, color: iconColor);
    }

    return const SizedBox.shrink();
  }

  void _handleApiError(dynamic error) {
    if (!mounted) return;

    final message = error
        .toString()
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(2)
        .join('\n');

    showErrorDialog(context, message, 'Erro');
  }
}

extension on double {
  double get log10 => math.log(this) / math.ln10;
}

class _DashboardInsightsPayload {
  const _DashboardInsightsPayload({
    required this.insights,
    required this.dailyInsights,
  });

  final Map<String, dynamic> insights;
  final List<Map<String, dynamic>> dailyInsights;
}

class _DailyInsightPoint {
  _DailyInsightPoint({
    required this.date,
    required this.reach,
    required this.spend,
    required this.linkClicks,
    required this.results,
  });

  factory _DailyInsightPoint.fromMap(
    Map<String, dynamic> map,
    double Function(dynamic value) parseToDouble,
  ) {
    final rawDate =
        map['date_start']?.toString() ?? map['date_stop']?.toString();
    DateTime? parsedDate;

    if (rawDate != null && rawDate.isNotEmpty) {
      parsedDate = DateTime.tryParse(rawDate);
    }

    return _DailyInsightPoint(
      date: parsedDate,
      reach: parseToDouble(map['reach']),
      spend: parseToDouble(map['spend']),
      linkClicks: parseToDouble(map['inline_link_clicks']),
      results: parseToDouble(
        map['CompleteRegistration'] ?? map['conversions'],
      ),
    );
  }

  final DateTime? date;
  final double reach;
  final double spend;
  final double linkClicks;
  final double results;
}

class _PdfSummaryMetric {
  const _PdfSummaryMetric({
    required this.title,
    required this.value,
  });

  final String title;
  final String value;
}
