# IO Connect

Aplicativo Flutter multiplataforma da IO Marketing Digital para centralizar captacao de leads, acompanhamento de campanhas e operacao interna em um ambiente unico com Firebase.

Este README foi preenchido com base em:

- o DMS presente em `DMS/Documento de Modelagem de Sistema - Eduardo Sotoriva - IO Connect - Finalizado.pdf`
- o estado atual do codigo em `lib/`
- a navegacao efetivamente exposta no app

## Visao Geral

O IO Connect foi criado para reduzir a dependencia de planilhas e integracoes instaveis no processo de captacao e acompanhamento de leads. O sistema concentra:

- autenticacao e controle de acesso por perfil
- leads recebidos e classificados dentro do app
- indicadores de campanhas integrados com dados da Meta
- operacoes administrativas de empresas, colaboradores, formularios e campanhas

O projeto possui estrutura Flutter para Android, iOS, Web, Windows, Linux e macOS, com foco claro em uso mobile e painel administrativo.

## Objetivo do Sistema

De acordo com o DMS, o objetivo do IO Connect e consolidar em tempo real:

- leads captados por formularios
- metricas de campanhas
- gestao de acesso por empresas e colaboradores
- informacoes operacionais da agencia em um unico painel

Na pratica, o codigo atual entrega esse objetivo principalmente por meio de Firebase Authentication, Cloud Firestore, Cloud Functions, Firebase Messaging e telas administrativas proprias.

## Funcionalidades Atuais

### 1. Autenticacao e controle de acesso

- Login por e-mail e senha com Firebase Authentication
- Opcao `Lembrar de mim` usando `flutter_secure_storage`
- Splash screen com redirecionamento automatico para login ou area autenticada
- `AuthGuard` para proteger rotas internas
- Controle de sessao unica por `sessionId`, evitando uso simultaneo da mesma conta em outro dispositivo
- Atualizacao de `lastActivity` do usuario logado
- Gravacao e remocao de token FCM no login/logout
- Permissoes dinamicas por usuario e empresa, refletidas em tempo real na interface

Permissoes utilizadas no projeto:

- `dashboard`
- `leads`
- `gerenciarParceiros`
- `gerenciarColaboradores`
- `configurarDash`
- `criarForm`
- `criarCampanha`
- `copiarTelefones`
- `alterarSenha`
- `gerenciarWhatsapp`
- `executarAPIs`

### 2. Navegacao principal

- Navegacao inferior no mobile
- Sidebar expansivel no desktop
- Paginas exibidas conforme permissao do usuario
- Tela de tutorial no primeiro acesso
- Popup de aniversario com base na data de nascimento/fundacao cadastrada

Paginas principais carregadas pela navegacao:

- Inicio / Dashboard
- Leads
- Painel Administrativo
- Configuracoes

### 3. Dashboard

O dashboard atual entrega a parte analitica principal do DMS com foco em KPIs de campanhas.

Funcionalidades observadas no codigo:

- carregamento de insights por conta de anuncio
- filtro por periodo com seletor de intervalo de datas
- filtro por campanha
- filtro por grupo de anuncios
- leitura de dados agregados salvos no Firestore
- consulta a Cloud Function `getInsights` para atualizar metricas

Indicadores exibidos atualmente:

- Alcance
- Valor Gasto
- Resultado
- Custo por Resultado
- Impressoes
- CPM
- Cliques no Link
- Custo por Clique no Link

### 4. Leads

A tela de leads entrega a visao operacional da captacao.

Funcionalidades atuais:

- listagem de leads em tempo real via Firestore
- visualizacao de leads de uma campanha especifica ou de todas as campanhas da empresa
- busca por nome
- filtro por campanha
- filtro por status
- contagem total de leads de acordo com os filtros aplicados
- visualizacao detalhada do lead em modal
- exibicao de campos dinamicos recebidos no formulario
- alteracao de status do lead sem recarregar toda a tela
- exclusao de lead

Status usados hoje:

- `Aguardando`
- `Atendendo`
- `Venda`
- `Recusado`

### 5. Painel Administrativo

O Painel Administrativo funciona como hub de gerenciamento interno. Os cards sao exibidos ou ocultados conforme as permissoes do usuario logado.

Modulos atualmente acessiveis pelo fluxo principal:

- Gerenciar Parceiros
- Gerenciar Colaboradores
- Gerenciar Formularios
- Gerenciar Campanhas
- Gerenciar WhatsApp

Comportamentos implementados:

- validacao de permissao em tempo real
- aviso de permissao revogada
- redirecionamento automatico quando o acesso deixa de existir

### 6. Gestao de empresas / parceiros

Use cases do DMS cobertos:

- ver empresas
- cadastrar empresas
- editar empresas
- excluir empresas

Funcionalidades atuais:

- listagem de parceiros cadastrados
- cadastro de nova empresa/parceiro via Cloud Function `createUserAndCompany`
- edicao de dados da empresa
- exclusao de empresa e usuarios vinculados via Cloud Function `deleteCompany`
- controle de permissoes da empresa
- configuracao de quantidade semanal de conteudo

Campos e configuracoes observados:

- nome da empresa
- e-mail
- CNPJ
- data final do contrato
- data de fundacao
- quantidade semanal de `Artes`
- quantidade semanal de `Videos`
- permissoes de acesso da conta
- alteracao de senha condicionada a permissao

### 7. Gestao de colaboradores

Use cases do DMS cobertos:

- ver colaboradores
- cadastrar colaboradores
- editar colaboradores
- excluir colaboradores

Funcionalidades atuais:

- listagem de colaboradores da empresa
- cadastro de colaborador via Cloud Function `createUserAndCompany`
- edicao de dados do colaborador
- exclusao de colaborador
- atribuicao de cargo e permissoes
- alteracao de senha quando o registro possui permissao para isso

Campos observados:

- nome
- e-mail
- cargo
- data de nascimento
- senha
- permissoes operacionais

### 8. Gestao de campanhas

Use cases do DMS cobertos:

- ver campanhas
- cadastrar campanhas
- editar campanhas
- excluir campanhas

Funcionalidades atuais:

- listagem de campanhas da empresa
- criacao de campanha
- edicao de campanha existente
- exclusao de campanha
- vinculo com empresa

Campos observados:

- nome da campanha
- descricao
- mensagem padrao
- data de inicio
- data de fim

O campo de mensagem padrao aceita placeholders usados no atendimento:

- `{nome_cliente}`
- `{nome_cliente_completo}`
- `{nome_usuario}`
- `{nome_empresa}`

### 9. Gestao de formularios

Use cases do DMS cobertos:

- ver formularios
- cadastrar formularios
- editar formularios
- excluir formularios

Este e um dos modulos mais completos do projeto atualmente.

Funcionalidades atuais:

- listagem de formularios por empresa e campanha
- filtro por empresa
- filtro por campanha
- criacao de formulario
- edicao de formulario
- duplicacao de formulario
- exclusao de formulario
- geracao automatica de HTML do formulario
- copia do HTML gerado para a area de transferencia
- persistencia do HTML e da configuracao dos campos no Firestore

Capacidades do construtor de formulario:

- nome do formulario
- URL de redirecionamento
- campos dinamicos
- validacao de nomes de campo em `snake_case`
- mascaras para campos
- configuracao visual dos inputs
- configuracao visual do botao de envio
- configuracao de cores de foco

Mascaras observadas no codigo:

- `email`
- `phone`
- `cpf`
- `cnpj`
- `date`

O HTML gerado envia os dados para a Cloud Function `addLead`, o que conecta diretamente o construtor de formulario ao fluxo de entrada de leads.

### 10. CRM / WhatsApp

Este modulo aparece como funcionalidade adicional ao escopo principal do DMS, mas ja esta implementado no codigo e acessivel pelo Painel Administrativo quando a permissao `gerenciarWhatsapp` esta ativa.

Funcionalidades atuais:

- listagem de conversas em `whatsappChats`
- busca por nome ou identificador do chat
- exibicao da ultima mensagem e quantidade de nao lidas
- detalhe da conversa com stream de mensagens em tempo real
- envio de mensagem de texto
- seletor de emojis
- envio de imagem
- captura por camera
- gravacao e envio de audio
- exibicao de mensagens de video
- exclusao de mensagens
- exclusao de chats selecionados

### 11. Configuracoes do usuario / empresa

Funcionalidades atuais:

- exibicao dos dados da conta logada
- leitura de dados tanto da colecao `users` quanto da colecao `empresas`
- toggle local para notificacoes
- botao de logout com confirmacao
- copia de telefones dos leads por campanha quando a permissao `copiarTelefones` esta ativa

Campos exibidos conforme tipo de conta:

- nome
- e-mail
- funcao
- CNPJ
- final do contrato

### 12. Conectividade e notificacoes

Funcionalidades atuais:

- monitoramento de conectividade com `connectivity_plus`
- dialogo de ausencia de internet na splash
- `ConnectivityBanner` usado nas telas principais
- inicializacao de notificacoes locais
- escuta de mensagens FCM em foreground
- salvamento automatico do token de notificacao no Firestore

## Aderencia ao DMS

Os seguintes casos de uso modelados no DMS estao cobertos no projeto atual:

- Login
- Visualizar Dashboard
- Visualizar Leads
- Painel ADM
- Ver Empresas
- Cadastrar Empresas
- Editar Empresas
- Excluir Empresas
- Ver Colaboradores
- Cadastrar Colaboradores
- Editar Colaboradores
- Excluir Colaboradores
- Ver Formularios
- Cadastrar Formularios
- Editar Formularios
- Excluir Formularios
- Ver Campanhas
- Cadastrar Campanhas
- Editar Campanhas
- Excluir Campanhas

## Regras de Negocio refletidas no app

O DMS define tres regras principais que aparecem refletidas no fluxo atual do sistema:

1. Somente a empresa desenvolvedora cria novas empresas/parceiros.
2. Empresas podem criar e gerenciar colaboradores.
3. A criacao e integracao de formularios fica concentrada na empresa desenvolvedora.

Essas regras aparecem principalmente no modelo de permissoes, no Painel Administrativo e no uso das Cloud Functions para criacao e exclusao de contas.

## Modulos presentes no codigo, mas fora do fluxo principal atual

Existem telas implementadas no projeto que nao estao expostas hoje no menu principal do Painel Administrativo:

- `Gerenciar APIs`
- `Configuracoes de Dashboard`

Observacao:

- o codigo dessas telas existe e usa permissoes como `executarAPIs` e `configurarDash`
- no `painel_adm.dart`, os cards desses modulos estao comentados no fluxo principal atual

## Estrutura de Dados Observada

Colecoes e subcolecoes usadas pelo app:

- `users`
- `empresas`
- `empresas/{empresaId}/campanhas`
- `empresas/{empresaId}/campanhas/{campanhaId}/leads`
- `empresas/{empresaId}/campanhas/{campanhaId}/forms`
- `whatsappChats`
- `whatsappChats/{chatId}/messages`
- `contasAnuncio`
- `insights`
- `dashboard`
- `APIs`

## Tecnologias Utilizadas

- Flutter / Dart
- Firebase Core
- Firebase Authentication
- Cloud Firestore
- Cloud Functions
- Firebase Storage
- Firebase Messaging
- Flutter Local Notifications
- Provider
- Shared Preferences
- Flutter Secure Storage
- Syncfusion Date Range Picker
- Image Picker
- Record / AudioPlayers
- Lottie

## Estrutura do Projeto

```text
lib/
  auth/                    Fluxo de autenticacao, guardas e provider
  data/models/             Models usados nas telas
  features/screens/        Modulos funcionais do app
    apis/
    campaign/
    collaborator/
    company/
    configurations/
    crm/
    dasboard/
    form/
    leads/
    panel/
    splash/
  util/
    CustomWidgets/         Widgets reutilizaveis
    routes/
    services/
    themes/
functions-legacy/          Cloud Functions antigas
functions-v2/              Cloud Functions em versao mais recente
DMS/                       Documentacao do estagio
```

## Como executar o projeto

### Pre-requisitos

- Flutter SDK compativel com o projeto
- Dart SDK compativel
- conta e projeto Firebase configurados
- dependencias das Cloud Functions, quando necessario

### Passos basicos

```bash
flutter pub get
flutter run
```

Para Web:

```bash
flutter run -d chrome
```

Para build:

```bash
flutter build apk
flutter build web
```

## Arquivos de referencia do estagio

Documentos localizados na pasta `DMS/`:

- `Documento de Modelagem de Sistema - Eduardo Sotoriva - IO Connect - Finalizado.pdf`
- `Documento de Modelagem de Sistema - Eduardo Sotoriva - IO Connect.doc`

## Status atual

O projeto ja possui as funcionalidades centrais do DMS implementadas e em uso no app:

- autenticacao
- dashboard de metricas
- gestao de leads
- painel administrativo
- CRUD de empresas
- CRUD de colaboradores
- CRUD de campanhas
- CRUD de formularios

Adicionalmente, o codigo ja inclui um modulo de CRM/WhatsApp e estruturas para gerenciamento de APIs e configuracoes avancadas de dashboard.
