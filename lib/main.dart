import 'dart:io' show Platform;

import 'package:app_io/auth/guard/auth_guard.dart';
import 'package:app_io/auth/login/login_page.dart';
import 'package:app_io/auth/providers/auth_provider.dart';
import 'package:app_io/data/models/LoginModel/login_page_model.dart';
import 'package:app_io/features/screens/dasboard/dashboard_page.dart';
import 'package:app_io/features/screens/leads/leads_page.dart';
import 'package:app_io/features/screens/panel/painel_adm.dart';
import 'package:app_io/features/screens/splash/splash_screen.dart';
import 'package:app_io/util/CustomWidgets/CustomTabBar/custom_tabBar.dart';
import 'package:app_io/util/services/connectivity_service.dart';
import 'package:app_io/util/themes/app_theme.dart';
import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'firebase_options.dart';

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Solicita a permissao de rastreamento antes de tudo.
  if (!kIsWeb && Platform.isIOS) {
    await _forceAppTrackingPermission();
  }

  // Inicialize o Firebase.
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  FirebaseFirestore.instance.settings = Settings(
    persistenceEnabled: false,
  );

  // Inicialize o servico de conectividade.
  final connectivityService = ConnectivityService();
  connectivityService.initialize();

  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
  }

  // Inicialize o Flutter Local Notifications.
  await initializeLocalNotifications();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => LoginPageModel()),
      ],
      child: MyApp(),
    ),
  );
}

Future<void> _forceAppTrackingPermission() async {
  print('Solicitando permissao de rastreamento...');
  var status = await AppTrackingTransparency.trackingAuthorizationStatus;

  // Forca a exibicao se a permissao nao foi decidida.
  while (status == TrackingStatus.notDetermined) {
    status = await AppTrackingTransparency.requestTrackingAuthorization();
    print('Status da permissao ATT: $status');
  }
}

Future<void> initializeLocalNotifications() async {
  const AndroidInitializationSettings androidSettings =
      AndroidInitializationSettings('@mipmap/ic_launcher');
  const DarwinInitializationSettings iosSettings =
      DarwinInitializationSettings();
  const WindowsInitializationSettings windowsSettings =
      WindowsInitializationSettings(
        appName: 'IO Connect',
        appUserModelId: 'com.ioconnect.app_io',
        guid: '22f7c8d5-8c19-4eb4-9d0d-7d3d2d5e0b21',
      );

  const InitializationSettings settings = InitializationSettings(
    android: androidSettings,
    iOS: iosSettings,
    windows: windowsSettings,
  );

  await flutterLocalNotificationsPlugin.initialize(settings: settings);
}

class MyApp extends StatefulWidget {
  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  FirebaseMessaging? _firebaseMessaging;

  @override
  void initState() {
    super.initState();

    _initializeFirebaseMessaging();

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    authProvider.listenToAuthChanges();
  }

  void _initializeFirebaseMessaging() async {
    try {
      _firebaseMessaging = FirebaseMessaging.instance;

      // Solicitar permissao no iOS.
      if (!kIsWeb && Platform.isIOS) {
        NotificationSettings settings =
            await _firebaseMessaging!.requestPermission(
              alert: true,
              badge: true,
              sound: true,
            );
        print(
          'Permissoes de notificacao: ${settings.authorizationStatus}',
        );
      }

      // Obter o token FCM e salva-lo no Firestore.
      _firebaseMessaging!.getToken().then((token) {
        if (token != null) {
          _saveTokenToFirestore(token);
        }
      });

      // Escutar atualizacoes de token.
      _firebaseMessaging!.onTokenRefresh.listen((newToken) {
        _saveTokenToFirestore(newToken);
      });

      // Escutar notificacoes no foreground.
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        print(
          'Mensagem recebida no foreground: ${message.notification?.title}',
        );
        if (message.notification != null) {
          _showNotification(
            message.notification!.title,
            message.notification!.body,
            message.data,
          );
        }
      });

      // Notificacoes quando o app e aberto a partir de uma notificacao.
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        print('Notificacao clicada: ${message.data}');
        // Logica ao abrir o app a partir da notificacao.
      });
    } catch (e) {
      print('Erro ao inicializar FirebaseMessaging: $e');
    }
  }

  void _saveTokenToFirestore(String token) async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final user = authProvider.user;
    if (user != null) {
      final userDoc =
          FirebaseFirestore.instance.collection('users').doc(user.uid);
      await userDoc.update({'fcmToken': token});
      print('Token atualizado no Firestore: $token');
    }
  }

  void _showNotification(
    String? title,
    String? body,
    Map<String, dynamic> payload,
  ) {
    const AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
          'high_importance_channel',
          'Notificacoes importantes',
          importance: Importance.max,
          priority: Priority.high,
        );

    const DarwinNotificationDetails iosDetails =
        DarwinNotificationDetails();

    const NotificationDetails platformDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    flutterLocalNotificationsPlugin.show(
      id: 0,
      title: title,
      body: body,
      notificationDetails: platformDetails,
      payload: payload.toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IO Connect',
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: [
        const Locale('en', ''),
        const Locale('pt', 'BR'),
      ],
      home: SplashScreen(),
      routes: {
        '/tabBar': (context) => AuthGuard(child: CustomTabBarPage()),
        '/dashboard': (context) => AuthGuard(child: DashboardPage()),
        '/leads': (context) => AuthGuard(child: LeadsPage()),
        '/login': (context) => LoginPage(),
        '/admin': (context) => AuthGuard(child: AdminPanelPage()),
      },
      onGenerateRoute: (settings) {
        return null;
      },
      onUnknownRoute: (settings) {
        return MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: Text('Erro 404'),
            ),
            body: Center(
              child: Text('Pagina nao encontrada!'),
            ),
          ),
        );
      },
    );
  }
}
