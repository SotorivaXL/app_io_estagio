const {onRequest, onCall, HttpsError} = require("firebase-functions/v2/https");
const {onSchedule} = require('firebase-functions/v2/scheduler');
const {onDocumentCreated} = require('firebase-functions/v2/firestore');
const logger = require("firebase-functions/logger");
const functions = require("firebase-functions/v2");
const admin = require('firebase-admin');
const axios = require('axios');
const cors = require('cors');
const express = require("express");
const crypto = require('crypto');
const metaAppConfig = require('./meta_app_config');
admin.initializeApp();
const db = admin.firestore();
const auth = admin.auth();
const app = express();
app.use(cors({ origin: true }));
const { defineSecret } = require('firebase-functions/params');
const { SQSClient, SendMessageCommand } = require("@aws-sdk/client-sqs");

const sqsClient = new SQSClient({
    region: process.env.AWS_REGION || "us-east-2",
    credentials: {
        accessKeyId: process.env.AWS_ACCESS_KEY_ID,
        secretAccessKey: process.env.AWS_SECRET_ACCESS_KEY,
    },
});

// Configuração centralizada
const META_CONFIG = {
    collection: 'APIs',
    docId: 'meta',
    fields: {
        clientId: 'metaClientID',
        clientSecret: 'metaClientSecret',
        refreshToken: 'metaRefreshToken',
        baseUrl: 'metaBaseURL'
    }
};

const META_COMPANY_COLLECTION = 'integracoes';
const META_COMPANY_DOC_ID = 'meta';
const META_OAUTH_STATE_COLLECTION = 'metaOauthStates';
const META_DEFAULT_SCOPES = ['ads_read', 'business_management'];
const META_INSIGHTS_FIELDS =
    'reach,cpm,impressions,inline_link_clicks,cost_per_inline_link_click,clicks,cost_per_conversion,conversions,cpc,inline_post_engagement,spend,date_start,date_stop';

function normalizeMetaApiVersion(apiVersion) {
    if (!apiVersion || typeof apiVersion !== 'string') {
        return 'v22.0';
    }

    return apiVersion.startsWith('v') ? apiVersion : `v${apiVersion}`;
}

async function getMetaAppSettings() {
    const data = metaAppConfig || {};
    if (!data.enabled) {
        throw new Error('A integração global da Meta está desativada.');
    }

    if (!data.appId || !data.appSecret || !data.redirectUri) {
        throw new Error('A configuração global do App Meta está incompleta.');
    }

    const apiVersion = normalizeMetaApiVersion(data.apiVersion);
    const scopes = Array.isArray(data.scopes) && data.scopes.length > 0
        ? data.scopes
        : META_DEFAULT_SCOPES;

    return {
        appId: data.appId,
        appSecret: data.appSecret,
        configId: data.configId || '',
        redirectUri: data.redirectUri,
        apiVersion,
        scopes,
        graphBaseUrl: `https://graph.facebook.com/${apiVersion}`,
        oauthDialogUrl: `https://www.facebook.com/${apiVersion}/dialog/oauth`,
    };
}

async function resolveCompanyIdForRequest(authUid, requestedCompanyId) {
    if (requestedCompanyId) {
        const companyDoc = await db.collection('empresas').doc(requestedCompanyId).get();
        if (!companyDoc.exists) {
            throw new Error('Empresa informada não encontrada.');
        }
        return requestedCompanyId;
    }

    const companyDoc = await db.collection('empresas').doc(authUid).get();
    if (companyDoc.exists) {
        return authUid;
    }

    const userDoc = await db.collection('users').doc(authUid).get();
    if (!userDoc.exists) {
        throw new Error('Usuário autenticado sem empresa vinculada.');
    }

    const createdBy = userDoc.data()?.createdBy;
    if (!createdBy) {
        throw new Error('Empresa vinculada não encontrada.');
    }

    return createdBy;
}

function getMetaIntegrationRef(companyId) {
    return db
        .collection('empresas')
        .doc(companyId)
        .collection(META_COMPANY_COLLECTION)
        .doc(META_COMPANY_DOC_ID);
}

function getTimestampMillis(timestampValue) {
    if (!timestampValue) {
        return 0;
    }

    if (typeof timestampValue.toMillis === 'function') {
        return timestampValue.toMillis();
    }

    if (typeof timestampValue === 'number') {
        return timestampValue;
    }

    return 0;
}

function formatMetaError(error) {
    return error?.response?.data?.error?.message || error?.message || 'Erro desconhecido da Meta.';
}

function createMetaInsightsSkeleton(startDate, endDate) {
    return {
        reach: 0,
        cpm: 0,
        impressions: 0,
        inline_link_clicks: 0,
        cost_per_inline_link_click: 0,
        clicks: 0,
        cost_per_conversion: 0,
        conversions: 0,
        cpc: 0,
        inline_post_engagement: 0,
        spend: 0,
        CompleteRegistration: 0,
        cost_per_result: 0,
        date_start: startDate,
        date_stop: endDate,
    };
}

function parseNumericValue(value) {
    if (typeof value === 'number') {
        return value;
    }

    if (typeof value === 'string') {
        const parsed = parseFloat(value);
        return Number.isNaN(parsed) ? null : parsed;
    }

    return null;
}

function enrichInsights(insights) {
    const normalized = {...insights};
    const spend = parseNumericValue(normalized.spend) || 0;
    const reach = parseNumericValue(normalized.reach) || 0;
    const linkClicks = parseNumericValue(normalized.inline_link_clicks) || 0;
    const conversions = parseNumericValue(
        normalized.CompleteRegistration ?? normalized.conversions,
    ) || 0;

    normalized.CompleteRegistration = conversions;
    normalized.cpm = reach > 0 ? (spend / reach) * 1000 : 0;
    normalized.cost_per_inline_link_click = linkClicks > 0 ? spend / linkClicks : 0;
    normalized.cost_per_result = conversions > 0 ? spend / conversions : 0;

    return normalized;
}

function mergeInsights(target, source) {
    const merged = {...target};

    Object.entries(source).forEach(([key, value]) => {
        if (key === 'date_start' || key === 'date_stop') {
            return;
        }

        const numericValue = parseNumericValue(value);
        if (numericValue === null) {
            return;
        }

        merged[key] = (parseNumericValue(merged[key]) || 0) + numericValue;
    });

    if (!merged.conversions && merged.CompleteRegistration) {
        merged.conversions = merged.CompleteRegistration;
    }

    return merged;
}

function aggregateInsightsArray(insightsArray, startDate, endDate) {
    if (!Array.isArray(insightsArray) || insightsArray.length === 0) {
        return createMetaInsightsSkeleton(startDate, endDate);
    }

    const aggregated = insightsArray.reduce((acc, insight) => {
        const merged = mergeInsights(acc, insight);
        return merged;
    }, createMetaInsightsSkeleton(startDate, endDate));

    aggregated.date_start = startDate;
    aggregated.date_stop = endDate;
    return enrichInsights(aggregated);
}

function normalizeDailyInsightsArray(insightsArray, startDate, endDate) {
    if (!Array.isArray(insightsArray) || insightsArray.length === 0) {
        return [];
    }

    return insightsArray.map((insight) => {
        const dateStart = insight.date_start || startDate;
        const dateStop = insight.date_stop || dateStart || endDate;

        return enrichInsights({
            ...createMetaInsightsSkeleton(dateStart, dateStop),
            ...insight,
            date_start: dateStart,
            date_stop: dateStop,
        });
    });
}

function mergeDailyInsightsCollections(targetMap, insightsArray, startDate, endDate) {
    const normalizedDailyInsights = normalizeDailyInsightsArray(
        insightsArray,
        startDate,
        endDate,
    );

    normalizedDailyInsights.forEach((insight) => {
        const dateKey = insight.date_start || startDate;
        const currentValue = targetMap.get(dateKey) || createMetaInsightsSkeleton(
            dateKey,
            insight.date_stop || dateKey,
        );

        const mergedValue = mergeInsights(currentValue, insight);
        mergedValue.date_start = dateKey;
        mergedValue.date_stop = insight.date_stop || dateKey;
        targetMap.set(dateKey, enrichInsights(mergedValue));
    });
}

function sortDailyInsights(dailyInsights) {
    return [...dailyInsights].sort((left, right) =>
        (left.date_start || '').localeCompare(right.date_start || ''),
    );
}

async function fetchMetaInsightsArray({
    graphBaseUrl,
    accessToken,
    entityId,
    level,
    startDate,
    endDate,
}) {
    const response = await axios.get(`${graphBaseUrl}/${entityId}/insights`, {
        params: {
            access_token: accessToken,
            fields: META_INSIGHTS_FIELDS,
            time_range: JSON.stringify({since: startDate, until: endDate}),
            time_increment: 1,
            level,
        },
    });

    return normalizeDailyInsightsArray(response.data?.data || [], startDate, endDate);
}

async function fetchMetaInsights({
    graphBaseUrl,
    accessToken,
    entityId,
    level,
    startDate,
    endDate,
}) {
    const insightsArray = await fetchMetaInsightsArray({
        graphBaseUrl,
        accessToken,
        entityId,
        level,
        startDate,
        endDate,
    });

    return aggregateInsightsArray(insightsArray, startDate, endDate);
}

async function fetchAllPages(url, params) {
    let nextUrl = url;
    let nextParams = params;
    const items = [];

    while (nextUrl) {
        const response = await axios.get(nextUrl, {params: nextParams});
        const data = response.data?.data;

        if (Array.isArray(data) && data.length > 0) {
            items.push(...data);
        }

        nextUrl = response.data?.paging?.next || null;
        nextParams = undefined;
    }

    return items;
}

function normalizeBusinessNode(business) {
    return {
        id: business.id?.toString() || '',
        name: business.name || 'Business Manager sem nome',
    };
}

function normalizeAdAccountNode(adAccount, businessMap) {
    const rawId = adAccount.id?.toString() || '';
    const numericId = adAccount.account_id?.toString() || rawId.replace(/^act_/, '');
    const apiId = rawId.startsWith('act_') ? rawId : `act_${numericId}`;
    const rawBusinessId = adAccount.business?.id?.toString() || '';
    const businessFallback = rawBusinessId ? businessMap.get(rawBusinessId) : null;

    return {
        id: apiId,
        numericId,
        name: adAccount.name || adAccount.account_name || `Conta ${numericId}`,
        businessId: rawBusinessId,
        businessName: adAccount.business?.name || businessFallback?.name || 'Sem BM',
        status: adAccount.account_status?.toString() || adAccount.status?.toString() || '',
        currency: adAccount.currency || '',
    };
}

function normalizeCampaignNode(campaign, adAccount) {
    return {
        id: campaign.id?.toString() || '',
        name: campaign.name || 'Campanha sem nome',
        adAccountId: adAccount.id,
        adAccountNumericId: adAccount.numericId,
        businessId: adAccount.businessId,
        businessName: adAccount.businessName,
        status: campaign.status?.toString() || '',
        effectiveStatus: campaign.effective_status?.toString() || '',
    };
}

function normalizeAdSetNode(adSet, campaignMap, adAccount) {
    const campaignId = adSet.campaign_id?.toString() || '';
    const campaignData = campaignMap.get(campaignId) || {};

    return {
        id: adSet.id?.toString() || '',
        name: adSet.name || 'Grupo sem nome',
        campaignId,
        campaignName: campaignData.name || '',
        adAccountId: adAccount.id,
        adAccountNumericId: adAccount.numericId,
        businessId: adAccount.businessId,
        businessName: adAccount.businessName,
        status: adSet.status?.toString() || '',
        effectiveStatus: adSet.effective_status?.toString() || '',
    };
}

async function syncCollectionDocuments(collectionRef, items) {
    const existingSnapshot = await collectionRef.get();
    const validIds = new Set(items.map((item) => item.id).filter(Boolean));
    const operations = [];

    existingSnapshot.forEach((doc) => {
        if (!validIds.has(doc.id)) {
            operations.push({type: 'delete', ref: doc.ref});
        }
    });

    items.forEach((item) => {
        if (!item.id) {
            return;
        }

        operations.push({
            type: 'set',
            ref: collectionRef.doc(item.id),
            data: sanitizeMetaData(item),
        });
    });

    for (let i = 0; i < operations.length; i += 400) {
        const batch = db.batch();
        const chunk = operations.slice(i, i + 400);

        chunk.forEach((operation) => {
            if (operation.type === 'delete') {
                batch.delete(operation.ref);
            } else {
                batch.set(operation.ref, operation.data, {merge: true});
            }
        });

        await batch.commit();
    }
}

async function clearCollectionDocuments(collectionRef) {
    const snapshot = await collectionRef.get();
    if (snapshot.empty) {
        return;
    }

    for (let i = 0; i < snapshot.docs.length; i += 400) {
        const batch = db.batch();
        const chunk = snapshot.docs.slice(i, i + 400);
        chunk.forEach((doc) => batch.delete(doc.ref));
        await batch.commit();
    }
}

async function refreshMetaCompanyAccessToken(companyId, settings, integrationData) {
    if (!integrationData?.accessToken) {
        throw new Error('A integração da Meta não possui access token salvo.');
    }

    const response = await axios.get(`${settings.graphBaseUrl}/oauth/access_token`, {
        params: {
            grant_type: 'fb_exchange_token',
            client_id: settings.appId,
            client_secret: settings.appSecret,
            fb_exchange_token: integrationData.accessToken,
        },
    });

    const expiresIn = response.data?.expires_in || 0;
    const expiresAt = expiresIn > 0
        ? admin.firestore.Timestamp.fromMillis(Date.now() + (expiresIn * 1000))
        : null;

    const updates = {
        accessToken: response.data.access_token,
        tokenExpiresAt: expiresAt,
        lastTokenRefreshAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };

    await getMetaIntegrationRef(companyId).set(updates, {merge: true});
    return {
        ...integrationData,
        ...updates,
    };
}

async function ensureFreshMetaAccessToken(companyId, settings, integrationData) {
    const expiresAtMillis = getTimestampMillis(integrationData?.tokenExpiresAt);

    if (!integrationData?.accessToken) {
        throw new Error('A integração da Meta ainda não possui token de acesso.');
    }

    if (!expiresAtMillis || expiresAtMillis - Date.now() < (2 * 24 * 60 * 60 * 1000)) {
        return refreshMetaCompanyAccessToken(companyId, settings, integrationData);
    }

    return integrationData;
}

async function syncMetaAssetsForCompanyInternal(companyId) {
    const settings = await getMetaAppSettings();
    const integrationRef = getMetaIntegrationRef(companyId);
    const integrationSnap = await integrationRef.get();

    if (!integrationSnap.exists) {
        throw new Error('Integração da Meta não encontrada para a empresa.');
    }

    await integrationRef.set({
        lastError: admin.firestore.FieldValue.delete(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});

    let integrationData = integrationSnap.data() || {};
    integrationData = await ensureFreshMetaAccessToken(companyId, settings, integrationData);

    const businessesRaw = await fetchAllPages(
        `${settings.graphBaseUrl}/me/businesses`,
        {
            access_token: integrationData.accessToken,
            fields: 'id,name',
        },
    );

    const businesses = businessesRaw.map(normalizeBusinessNode).filter((item) => item.id);
    const businessMap = new Map(businesses.map((item) => [item.id, item]));

    const adAccountsRaw = await fetchAllPages(
        `${settings.graphBaseUrl}/me/adaccounts`,
        {
            access_token: integrationData.accessToken,
            fields: 'id,account_id,name,account_status,currency,business{id,name}',
        },
    );

    const adAccounts = adAccountsRaw
        .map((item) => normalizeAdAccountNode(item, businessMap))
        .filter((item) => item.id);

    const campaigns = [];
    const adSets = [];
    const campaignMap = new Map();

    for (const adAccount of adAccounts) {
        const campaignItems = await fetchAllPages(
            `${settings.graphBaseUrl}/${adAccount.id}/campaigns`,
            {
                access_token: integrationData.accessToken,
                fields: 'id,name,status,effective_status',
            },
        );

        campaignItems
            .map((item) => normalizeCampaignNode(item, adAccount))
            .filter((item) => item.id)
            .forEach((item) => {
                campaigns.push(item);
                campaignMap.set(item.id, item);
            });

        const adSetItems = await fetchAllPages(
            `${settings.graphBaseUrl}/${adAccount.id}/adsets`,
            {
                access_token: integrationData.accessToken,
                fields: 'id,name,campaign_id,status,effective_status',
            },
        );

        adSetItems
            .map((item) => normalizeAdSetNode(item, campaignMap, adAccount))
            .filter((item) => item.id)
            .forEach((item) => adSets.push(item));
    }

    await syncCollectionDocuments(integrationRef.collection('businesses'), businesses);
    await syncCollectionDocuments(integrationRef.collection('contasAnuncio'), adAccounts);
    await syncCollectionDocuments(integrationRef.collection('campanhas'), campaigns);
    await syncCollectionDocuments(integrationRef.collection('gruposAnuncio'), adSets);

    const currentSelectedIds = Array.isArray(integrationData.selectedAdAccountIds)
        ? integrationData.selectedAdAccountIds.map((item) => item.toString())
        : [];
    const availableIds = new Set(adAccounts.map((item) => item.id));
    const selectedAdAccountIds = currentSelectedIds.filter((item) => availableIds.has(item));
    const finalSelectedIds = selectedAdAccountIds.length > 0
        ? selectedAdAccountIds
        : adAccounts.map((item) => item.id);

    const selectedAdAccountNames = adAccounts
        .filter((item) => finalSelectedIds.includes(item.id))
        .map((item) => item.name);

    const selectedBusinessIds = [
        ...new Set(
            adAccounts
                .filter((item) => finalSelectedIds.includes(item.id))
                .map((item) => item.businessId)
                .filter(Boolean),
        ),
    ];

    await integrationRef.set({
        provider: 'meta',
        status: 'connected',
        selectedAdAccountIds: finalSelectedIds,
        selectedAdAccountNames,
        selectedBusinessIds,
        businessesCount: businesses.length,
        adAccountsCount: adAccounts.length,
        campaignsCount: campaigns.length,
        adSetsCount: adSets.length,
        lastSyncAt: admin.firestore.FieldValue.serverTimestamp(),
        lastError: admin.firestore.FieldValue.delete(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});

    return {
        businessesCount: businesses.length,
        adAccountsCount: adAccounts.length,
        campaignsCount: campaigns.length,
        adSetsCount: adSets.length,
        selectedAdAccountIds: finalSelectedIds,
    };
}

function renderMetaCallbackPage({title, message, isSuccess, appRedirectUrl = ''}) {
    const accentColor = isSuccess ? '#6B00E3' : '#DD000A';
    const shouldRedirect = Boolean(appRedirectUrl);
    const safeAppRedirectUrl = shouldRedirect ? appRedirectUrl.replace(/"/g, '&quot;') : '';

    return `
<!DOCTYPE html>
<html lang="pt-BR">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${title}</title>
  <style>
    body {
      margin: 0;
      font-family: Poppins, Arial, sans-serif;
      background: #f5f8fe;
      color: #18191A;
      display: flex;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      padding: 24px;
    }
    .card {
      width: 100%;
      max-width: 540px;
      background: #ffffff;
      border-radius: 20px;
      padding: 32px;
      box-shadow: 0 18px 45px rgba(0, 0, 0, 0.08);
      text-align: center;
    }
    .badge {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      width: 70px;
      height: 70px;
      border-radius: 999px;
      background: ${accentColor};
      color: #ffffff;
      font-size: 34px;
      margin-bottom: 18px;
    }
    h1 {
      margin: 0 0 12px;
      font-size: 28px;
    }
    p {
      margin: 0;
      line-height: 1.6;
      font-size: 16px;
    }
    .actions {
      margin-top: 24px;
    }
    .button {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      min-height: 48px;
      padding: 0 20px;
      border-radius: 14px;
      background: ${accentColor};
      color: #ffffff;
      font-weight: 600;
      font-size: 15px;
      text-decoration: none;
    }
    .helper {
      margin-top: 14px;
      color: #5f6368;
      font-size: 14px;
    }
  </style>
</head>
<body>
  <div class="card">
    <div class="badge">${isSuccess ? '✓' : '!'}</div>
    <h1>${title}</h1>
    <p>${message}</p>
    ${shouldRedirect ? `
    <div class="actions">
      <a class="button" href="${safeAppRedirectUrl}">Voltar para o aplicativo</a>
      <div class="helper">Se o aplicativo não abrir automaticamente, toque no botão acima.</div>
    </div>` : ''}
  </div>
  ${shouldRedirect ? `
  <script>
    window.setTimeout(function() {
      window.location.href = "${safeAppRedirectUrl}";
    }, 1200);
  </script>` : ''}
</body>
</html>`;
}

function applyCors(res, methods = 'POST') {
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Methods', methods);
    res.set('Access-Control-Allow-Headers', 'Content-Type');
}

function parseRequestBody(req) {
    if (req.body && Object.keys(req.body).length > 0) {
        return req.body;
    }

    if (req.rawBody) {
        try {
            return JSON.parse(req.rawBody.toString());
        } catch (error) {
            throw new Error('Corpo da requisição inválido.');
        }
    }

    return {};
}

exports.sendNewLeadNotification = onDocumentCreated(
    'empresas/{empresaId}/campanhas/{campanhaId}/leads/{leadId}',
    async (event) => {
        try {
            console.log("Função sendNewLeadNotification iniciada.");

            // Obtenha o snapshot e os parâmetros do evento
            const snap = event.data;
            const { empresaId, campanhaId, leadId } = event.params;

            // Busca o documento da campanha
            const campanhaDoc = await admin.firestore()
                .collection('empresas')
                .doc(empresaId)
                .collection('campanhas')
                .doc(campanhaId)
                .get();

            if (!campanhaDoc.exists) {
                console.error(`Campanha com ID ${campanhaId} não encontrada para a empresa ${empresaId}`);
                return;
            }

            const nomeCampanha = campanhaDoc.data().nome_campanha;
            const tokensSet = new Set();

            // Adiciona token da empresa, se existir
            const empresaDoc = await admin.firestore()
                .collection('empresas')
                .doc(empresaId)
                .get();
            if (empresaDoc.exists && empresaDoc.data().fcmToken) {
                tokensSet.add(empresaDoc.data().fcmToken);
            }

            // Adiciona tokens dos usuários vinculados à empresa
            const usersSnapshot = await admin.firestore()
                .collection('users')
                .where('createdBy', '==', empresaId)
                .get();
            usersSnapshot.forEach(userDoc => {
                if (userDoc.data().fcmToken) {
                    tokensSet.add(userDoc.data().fcmToken);
                }
            });

            const tokens = Array.from(tokensSet).filter(token => token);
            if (tokens.length === 0) {
                console.log(`Nenhum token válido encontrado para a empresa ${empresaId}.`);
                return;
            }

            // Prepara o payload da notificação
            const payload = {
                notification: {
                    title: 'Novo Lead!',
                    body: `Você tem um novo lead na campanha ${nomeCampanha}`,
                },
                data: {
                    leadId: String(leadId),
                    campanhaId: String(campanhaId),
                    empresaId: String(empresaId),
                },
            };

            // Cria um array de mensagens, uma para cada token
            const messages = tokens.map(token => ({
                token,
                notification: payload.notification,
                data: payload.data,
            }));

            // Loga o array de mensagens para depuração
            console.log("Array de mensagens a ser enviado:", JSON.stringify(messages, null, 2));

            // Envia as mensagens utilizando sendEach
            console.log("Enviando mensagem...");
            const response = await admin.messaging().sendEach(messages);
            console.log(`Resposta do sendEach: ${JSON.stringify(response, null, 2)}`);

            console.log(`${response.successCount} notificações enviadas com sucesso.`);
            if (response.failureCount > 0) {
                response.responses.forEach((resp, idx) => {
                    if (!resp.success) {
                        console.error(`Erro ao enviar para o token ${messages[idx].token}: ${resp.error.message}`);
                    }
                });
            }
        } catch (error) {
            console.error('Erro ao enviar notificação:', error);
            if (error.errorInfo) {
                console.error("Detalhes do error.errorInfo:", JSON.stringify(error.errorInfo, null, 2));
            }
            console.error("Stack Trace:", error.stack);
            return;
        }
    }
);

// Função agendada para verificar a cada minuto
exports.checkUserActivity_v2 = onSchedule('every 1 minutes', async (event) => {
    console.log('Iniciando verificação de atividade dos usuários...');

    try {
        // Parâmetros para listagem de usuários
        const maxResults = 1000; // Máximo de usuários por chamada
        let nextPageToken = undefined;
        let allUsers = [];

        // Paginação para listar todos os usuários
        do {
            const listUsersResult = await admin.auth().listUsers(maxResults, nextPageToken);
            allUsers = allUsers.concat(listUsersResult.users);
            nextPageToken = listUsersResult.pageToken;
        } while (nextPageToken);

        console.log(`Total de usuários encontrados: ${allUsers.length}`);

        const now = admin.firestore.Timestamp.now();
        const cutoffTime = now.toMillis() - (72 * 60 * 60 * 1000); // 72 horas atrás

        const promises = allUsers.map(async (userRecord) => {
            const uid = userRecord.uid;

            // Tentar obter o documento do usuário na coleção 'users'
            let userDocRef = db.collection('users').doc(uid);
            let userDoc = await userDocRef.get();

            if (!userDoc.exists) {
                // Se não encontrado em 'users', tentar em 'empresas'
                userDocRef = db.collection('empresas').doc(uid);
                userDoc = await userDocRef.get();

                if (!userDoc.exists) {
                    console.log(`Documento do usuário não encontrado para UID: ${uid}`);
                    return;
                }
            }

            const userData = userDoc.data();

            if (!userData.lastActivity) {
                console.log(`Campo 'lastActivity' ausente para UID: ${uid}`);
                return;
            }

            const lastActivity = userData.lastActivity.toMillis();

            if (lastActivity < cutoffTime) {
                console.log(`Usuário inativo encontrado: UID=${uid}`);

                // Revogar tokens para forçar logout
                await admin.auth().revokeRefreshTokens(uid);
                console.log(`Tokens revogados para UID: ${uid}`);

                // Atualizar documento do usuário removendo fcmToken e sessionId
                await userDocRef.update({
                    fcmToken: admin.firestore.FieldValue.delete(),
                    sessionId: admin.firestore.FieldValue.delete(),
                });
                console.log(`Campos 'fcmToken' e 'sessionId' removidos para UID: ${uid}`);
            }
        });

        // Executar todas as promessas em paralelo
        await Promise.all(promises);

        console.log('Verificação de atividade concluída.');
    } catch (error) {
        console.error('Erro durante a verificação de atividade dos usuários:', error);
    }

    return;
});

// Função para renovar o token (executada a cada minuto)
exports.scheduledTokenRefresh_v2 = onSchedule('every 1 minutes', async (event) => {
    try {
        const docRef = admin.firestore().collection(META_CONFIG.collection).doc(META_CONFIG.docId);
        const doc = await docRef.get();

        if (!doc.exists) throw new Error('Documento de configuração não encontrado');

        const data = doc.data();
        const expiresAt = data.expiresAt || 0;

        // Renova se expirar em menos de 5 minutos
        if (Date.now() > (expiresAt - 300000)) {
            const response = await axios.get(`${data[META_CONFIG.fields.baseUrl]}/oauth/access_token`, {
                params: {
                    grant_type: 'fb_exchange_token',
                    client_id: data[META_CONFIG.fields.clientId],
                    client_secret: data[META_CONFIG.fields.clientSecret],
                    fb_exchange_token: data[META_CONFIG.fields.refreshToken]
                }
            });

            await docRef.update({
                access_token: response.data.access_token,
                expiresAt: Date.now() + (response.data.expires_in * 1000),
                lastRefresh: admin.firestore.FieldValue.serverTimestamp()
            });

            console.log('Token renovado com sucesso!');
        }
        return;
    } catch (error) {
        console.error('Erro na renovação do token:', error);
        return;
    }
});

exports.scheduledMetaCompanyTokenRefresh = onSchedule('every 12 hours', async () => {
    try {
        const settings = await getMetaAppSettings();
        const integrationsSnapshot = await db
            .collectionGroup(META_COMPANY_COLLECTION)
            .where('provider', '==', 'meta')
            .get();

        for (const doc of integrationsSnapshot.docs) {
            if (doc.id !== META_COMPANY_DOC_ID) {
                continue;
            }

            const companyId = doc.ref.parent.parent?.id;
            if (!companyId) {
                continue;
            }

            const data = doc.data() || {};
            if (!data.accessToken) {
                continue;
            }

            try {
                await ensureFreshMetaAccessToken(companyId, settings, data);
            } catch (error) {
                await getMetaIntegrationRef(companyId).set({
                    status: 'error',
                    lastError: formatMetaError(error),
                    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
                }, {merge: true});
            }
        }
    } catch (error) {
        console.error('Erro na renovação agendada dos tokens Meta por empresa:', error);
    }
});

exports.startMetaBusinessConnection = onCall(async (request) => {
    const authUid = request.auth?.uid;
    logger.info('startMetaBusinessConnection callable recebida', {
        hasAuth: !!authUid,
        empresaId: request.data?.empresaId || null,
    });
    const companyId = await resolveCompanyIdForRequest(authUid, request.data?.empresaId);
    const settings = await getMetaAppSettings();
    const state = crypto.randomBytes(24).toString('hex');

    await db.collection(META_OAUTH_STATE_COLLECTION).doc(state).set({
        companyId,
        createdBy: authUid || companyId,
        used: false,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        expiresAt: admin.firestore.Timestamp.fromMillis(
            Date.now() + (15 * 60 * 1000),
        ),
    });

    await getMetaIntegrationRef(companyId).set({
        provider: 'meta',
        oauthState: state,
        lastError: admin.firestore.FieldValue.delete(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});

    const query = new URLSearchParams({
        client_id: settings.appId,
        redirect_uri: settings.redirectUri,
        state,
        response_type: 'code',
        scope: settings.scopes.join(','),
    });

    if (settings.configId) {
        query.set('config_id', settings.configId);
    }

    return {
        authorizationUrl: `${settings.oauthDialogUrl}?${query.toString()}`,
        state,
    };
});

exports.startMetaBusinessConnectionHttp = onRequest(async (req, res) => {
    applyCors(res, 'POST');

    if (req.method === 'OPTIONS') {
        return res.status(204).send('');
    }

    try {
        const body = parseRequestBody(req);
        logger.info('startMetaBusinessConnectionHttp recebida', {
            empresaId: body.empresaId || null,
            method: req.method,
        });

        const companyId = await resolveCompanyIdForRequest(null, body.empresaId);
        const settings = await getMetaAppSettings();
        const state = crypto.randomBytes(24).toString('hex');

        await db.collection(META_OAUTH_STATE_COLLECTION).doc(state).set({
            companyId,
            createdBy: companyId,
            used: false,
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
            expiresAt: admin.firestore.Timestamp.fromMillis(
                Date.now() + (15 * 60 * 1000),
            ),
        });

        await getMetaIntegrationRef(companyId).set({
            provider: 'meta',
            oauthState: state,
            lastError: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        const query = new URLSearchParams({
            client_id: settings.appId,
            redirect_uri: settings.redirectUri,
            state,
            response_type: 'code',
            scope: settings.scopes.join(','),
        });

        if (settings.configId) {
            query.set('config_id', settings.configId);
        }

        return res.status(200).json({
            status: 'success',
            authorizationUrl: `${settings.oauthDialogUrl}?${query.toString()}`,
            state,
            companyId,
        });
    } catch (error) {
        logger.error('Erro em startMetaBusinessConnectionHttp', {
            message: formatMetaError(error),
            stack: error?.stack || null,
        });
        return res.status(500).json({
            status: 'error',
            message: formatMetaError(error),
        });
    }
});

exports.metaConnectCallback = onRequest(async (req, res) => {
    res.set('Content-Type', 'text/html; charset=utf-8');

    const state = req.query.state?.toString() || '';
    const code = req.query.code?.toString() || '';
    const errorReason = req.query.error_reason?.toString() || req.query.error?.toString() || '';
    const errorDescription = req.query.error_description?.toString() || '';
    const defaultAppRedirectUrl = 'ioconnect://meta-auth';
    logger.info('metaConnectCallback recebida', {
        hasState: !!state,
        hasCode: !!code,
        hasErrorReason: !!errorReason,
        userAgent: req.get('user-agent') || null,
    });

    if (!state) {
        return res.status(400).send(renderMetaCallbackPage({
            title: 'Falha na conexão',
            message: 'O retorno da Meta não trouxe o identificador da autenticação.',
            isSuccess: false,
            appRedirectUrl: defaultAppRedirectUrl,
        }));
    }

    const stateRef = db.collection(META_OAUTH_STATE_COLLECTION).doc(state);
    const stateSnap = await stateRef.get();

    if (!stateSnap.exists) {
        return res.status(400).send(renderMetaCallbackPage({
            title: 'Conexão inválida',
            message: 'Este retorno da Meta não corresponde a uma autenticação pendente.',
            isSuccess: false,
            appRedirectUrl: defaultAppRedirectUrl,
        }));
    }

    const stateData = stateSnap.data() || {};
    const companyId = stateData.companyId?.toString() || '';
    const appRedirectUrl = companyId
        ? `ioconnect://meta-auth?companyId=${encodeURIComponent(companyId)}`
        : defaultAppRedirectUrl;

    if (!companyId) {
        return res.status(400).send(renderMetaCallbackPage({
            title: 'Conexão inválida',
            message: 'A empresa vinculada a esta autenticação não foi encontrada.',
            isSuccess: false,
            appRedirectUrl,
        }));
    }

    const integrationRef = getMetaIntegrationRef(companyId);
    const expiresAtMillis = getTimestampMillis(stateData.expiresAt);
    if (stateData.used || (expiresAtMillis && expiresAtMillis < Date.now())) {
        return res.status(400).send(renderMetaCallbackPage({
            title: 'Conexão expirada',
            message: 'Esta autenticação já foi utilizada ou expirou. Inicie a conexão novamente no aplicativo.',
            isSuccess: false,
            appRedirectUrl,
        }));
    }

    if (errorReason || !code) {
        const errorMessage = errorDescription || errorReason || 'A Meta cancelou ou interrompeu a autenticação.';
        await integrationRef.set({
            status: 'error',
            lastError: errorMessage,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});
        await stateRef.set({
            used: true,
            errorMessage,
            finishedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        return res.status(400).send(renderMetaCallbackPage({
            title: 'Falha na conexão',
            message: errorMessage,
            isSuccess: false,
            appRedirectUrl,
        }));
    }

    try {
        const settings = await getMetaAppSettings();
        const shortLivedTokenResponse = await axios.get(
            `${settings.graphBaseUrl}/oauth/access_token`,
            {
                params: {
                    client_id: settings.appId,
                    client_secret: settings.appSecret,
                    redirect_uri: settings.redirectUri,
                    code,
                },
            },
        );

        let accessToken = shortLivedTokenResponse.data.access_token;
        let expiresIn = shortLivedTokenResponse.data.expires_in || 0;

        try {
            const longLivedTokenResponse = await axios.get(
                `${settings.graphBaseUrl}/oauth/access_token`,
                {
                    params: {
                        grant_type: 'fb_exchange_token',
                        client_id: settings.appId,
                        client_secret: settings.appSecret,
                        fb_exchange_token: accessToken,
                    },
                },
            );

            accessToken = longLivedTokenResponse.data.access_token || accessToken;
            expiresIn = longLivedTokenResponse.data.expires_in || expiresIn;
        } catch (exchangeError) {
            console.warn('Não foi possível converter o token da Meta para longa duração:', formatMetaError(exchangeError));
        }

        const meResponse = await axios.get(`${settings.graphBaseUrl}/me`, {
            params: {
                access_token: accessToken,
                fields: 'id,name',
            },
        });

        const tokenExpiresAt = expiresIn > 0
            ? admin.firestore.Timestamp.fromMillis(Date.now() + (expiresIn * 1000))
            : null;

        await integrationRef.set({
            provider: 'meta',
            status: 'connected',
            accessToken,
            tokenExpiresAt,
            demoMode: admin.firestore.FieldValue.delete(),
            demoModeLabel: admin.firestore.FieldValue.delete(),
            metaUserId: meResponse.data?.id || '',
            metaUserName: meResponse.data?.name || '',
            connectedAt: admin.firestore.FieldValue.serverTimestamp(),
            connectedBy: stateData.createdBy || '',
            lastError: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        await stateRef.set({
            used: true,
            finishedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        await syncMetaAssetsForCompanyInternal(companyId);

        return res.status(200).send(renderMetaCallbackPage({
            title: 'Conexão concluída',
            message: 'A conta da Meta foi conectada com sucesso. Você já pode voltar ao aplicativo e atualizar a tela.',
            isSuccess: true,
            appRedirectUrl,
        }));
    } catch (error) {
        const errorMessage = formatMetaError(error);
        await integrationRef.set({
            status: 'error',
            lastError: errorMessage,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});
        await stateRef.set({
            used: true,
            errorMessage,
            finishedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        return res.status(500).send(renderMetaCallbackPage({
            title: 'Falha na conexão',
            message: errorMessage,
            isSuccess: false,
            appRedirectUrl,
        }));
    }
});

exports.syncMetaAssetsForCompany = onCall(async (request) => {
    const authUid = request.auth?.uid;
    logger.info('syncMetaAssetsForCompany callable recebida', {
        hasAuth: !!authUid,
        empresaId: request.data?.empresaId || null,
    });
    try {
        const companyId = await resolveCompanyIdForRequest(authUid, request.data?.empresaId);
        const result = await syncMetaAssetsForCompanyInternal(companyId);
        return {
            status: 'success',
            ...result,
        };
    } catch (error) {
        throw new HttpsError(
            'internal',
            formatMetaError(error),
        );
    }
});

exports.syncMetaAssetsForCompanyHttp = onRequest(async (req, res) => {
    applyCors(res, 'POST');

    if (req.method === 'OPTIONS') {
        return res.status(204).send('');
    }

    try {
        const body = parseRequestBody(req);
        logger.info('syncMetaAssetsForCompanyHttp recebida', {
            empresaId: body.empresaId || null,
            method: req.method,
        });

        const companyId = await resolveCompanyIdForRequest(null, body.empresaId);
        const result = await syncMetaAssetsForCompanyInternal(companyId);
        return res.status(200).json({
            status: 'success',
            ...result,
            companyId,
        });
    } catch (error) {
        logger.error('Erro em syncMetaAssetsForCompanyHttp', {
            message: formatMetaError(error),
            stack: error?.stack || null,
        });
        return res.status(500).json({
            status: 'error',
            message: formatMetaError(error),
        });
    }
});

exports.disconnectMetaIntegration = onCall(async (request) => {
    const authUid = request.auth?.uid;
    logger.info('disconnectMetaIntegration callable recebida', {
        hasAuth: !!authUid,
        empresaId: request.data?.empresaId || null,
    });
    try {
        const companyId = await resolveCompanyIdForRequest(authUid, request.data?.empresaId);
        const integrationRef = getMetaIntegrationRef(companyId);

        await clearCollectionDocuments(integrationRef.collection('businesses'));
        await clearCollectionDocuments(integrationRef.collection('contasAnuncio'));
        await clearCollectionDocuments(integrationRef.collection('campanhas'));
        await clearCollectionDocuments(integrationRef.collection('gruposAnuncio'));

        await integrationRef.set({
            provider: 'meta',
            status: 'nao_conectado',
            accessToken: admin.firestore.FieldValue.delete(),
            tokenExpiresAt: admin.firestore.FieldValue.delete(),
            demoMode: admin.firestore.FieldValue.delete(),
            demoModeLabel: admin.firestore.FieldValue.delete(),
            metaUserId: admin.firestore.FieldValue.delete(),
            metaUserName: admin.firestore.FieldValue.delete(),
            selectedAdAccountIds: [],
            selectedAdAccountNames: [],
            selectedBusinessIds: [],
            lastError: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        return {
            status: 'success',
        };
    } catch (error) {
        throw new HttpsError(
            'internal',
            formatMetaError(error),
        );
    }
});

exports.disconnectMetaIntegrationHttp = onRequest(async (req, res) => {
    applyCors(res, 'POST');

    if (req.method === 'OPTIONS') {
        return res.status(204).send('');
    }

    try {
        const body = parseRequestBody(req);
        logger.info('disconnectMetaIntegrationHttp recebida', {
            empresaId: body.empresaId || null,
            method: req.method,
        });

        const companyId = await resolveCompanyIdForRequest(null, body.empresaId);
        const integrationRef = getMetaIntegrationRef(companyId);

        await clearCollectionDocuments(integrationRef.collection('businesses'));
        await clearCollectionDocuments(integrationRef.collection('contasAnuncio'));
        await clearCollectionDocuments(integrationRef.collection('campanhas'));
        await clearCollectionDocuments(integrationRef.collection('gruposAnuncio'));

        await integrationRef.set({
            provider: 'meta',
            status: 'nao_conectado',
            accessToken: admin.firestore.FieldValue.delete(),
            tokenExpiresAt: admin.firestore.FieldValue.delete(),
            demoMode: admin.firestore.FieldValue.delete(),
            demoModeLabel: admin.firestore.FieldValue.delete(),
            metaUserId: admin.firestore.FieldValue.delete(),
            metaUserName: admin.firestore.FieldValue.delete(),
            selectedAdAccountIds: [],
            selectedAdAccountNames: [],
            selectedBusinessIds: [],
            lastError: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});

        return res.status(200).json({
            status: 'success',
            companyId,
        });
    } catch (error) {
        logger.error('Erro em disconnectMetaIntegrationHttp', {
            message: formatMetaError(error),
            stack: error?.stack || null,
        });
        return res.status(500).json({
            status: 'error',
            message: formatMetaError(error),
        });
    }
});

exports.getCompanyMetaInsights = onCall(async (request) => {
    const authUid = request.auth?.uid;
    logger.info('getCompanyMetaInsights callable recebida', {
        hasAuth: !!authUid,
        empresaId: request.data?.empresaId || null,
        level: request.data?.level || null,
        entityId: request.data?.entityId || null,
    });
    const startDate = request.data?.startDate?.toString();
    const endDate = request.data?.endDate?.toString() || startDate;
    const level = request.data?.level?.toString();
    const entityId = request.data?.entityId?.toString();

    if (!startDate) {
        throw new HttpsError(
            'invalid-argument',
            'A data inicial é obrigatória.',
        );
    }

    try {
        const companyId = await resolveCompanyIdForRequest(authUid, request.data?.empresaId);
        const settings = await getMetaAppSettings();
        const integrationRef = getMetaIntegrationRef(companyId);
        const integrationSnap = await integrationRef.get();

        if (!integrationSnap.exists) {
            throw new Error('A integração da Meta não foi encontrada para a empresa.');
        }

        let integrationData = integrationSnap.data() || {};
        integrationData = await ensureFreshMetaAccessToken(companyId, settings, integrationData);

        let insights;
        let dailyInsights = [];

        if (level && entityId) {
            const normalizedLevel = level.toLowerCase();
            if (!['account', 'campaign', 'adset'].includes(normalizedLevel)) {
                throw new Error('Nível inválido. Use account, campaign ou adset.');
            }

            dailyInsights = await fetchMetaInsightsArray({
                graphBaseUrl: settings.graphBaseUrl,
                accessToken: integrationData.accessToken,
                entityId,
                level: normalizedLevel,
                startDate,
                endDate,
            });
            insights = aggregateInsightsArray(dailyInsights, startDate, endDate);
        } else {
            const selectedAdAccountIds = Array.isArray(integrationData.selectedAdAccountIds)
                ? integrationData.selectedAdAccountIds.map((item) => item.toString())
                : [];

            if (selectedAdAccountIds.length === 0) {
                throw new Error('Nenhuma conta de anúncio foi selecionada para esta empresa.');
            }

            let aggregatedInsights = createMetaInsightsSkeleton(startDate, endDate);

            for (const adAccountId of selectedAdAccountIds) {
                const accountInsights = await fetchMetaInsights({
                    graphBaseUrl: settings.graphBaseUrl,
                    accessToken: integrationData.accessToken,
                    entityId: adAccountId,
                    level: 'account',
                    startDate,
                    endDate,
                });
                aggregatedInsights = mergeInsights(aggregatedInsights, accountInsights);
            }

            aggregatedInsights.date_start = startDate;
            aggregatedInsights.date_stop = endDate;
            insights = enrichInsights(aggregatedInsights);
        }

        return {
            status: 'success',
            insights,
        };
    } catch (error) {
        throw new HttpsError(
            'internal',
            formatMetaError(error),
        );
    }
});

exports.getCompanyMetaInsightsHttp = onRequest(async (req, res) => {
    applyCors(res, 'POST');

    if (req.method === 'OPTIONS') {
        return res.status(204).send('');
    }

    try {
        const body = parseRequestBody(req);
        logger.info('getCompanyMetaInsightsHttp recebida', {
            empresaId: body.empresaId || null,
            level: body.level || null,
            entityId: body.entityId || null,
            startDate: body.startDate || null,
            endDate: body.endDate || null,
        });

        const startDate = body.startDate?.toString();
        const endDate = body.endDate?.toString() || startDate;
        const level = body.level?.toString();
        const entityId = body.entityId?.toString();

        if (!startDate) {
            return res.status(400).json({
                status: 'error',
                message: 'A data inicial é obrigatória.',
            });
        }

        const companyId = await resolveCompanyIdForRequest(null, body.empresaId);
        const settings = await getMetaAppSettings();
        const integrationRef = getMetaIntegrationRef(companyId);
        const integrationSnap = await integrationRef.get();

        if (!integrationSnap.exists) {
            throw new Error('A integração da Meta não foi encontrada para a empresa.');
        }

        let integrationData = integrationSnap.data() || {};
        integrationData = await ensureFreshMetaAccessToken(companyId, settings, integrationData);

        let insights;
        let dailyInsights = [];

        if (level && entityId) {
            const normalizedLevel = level.toLowerCase();
            if (!['account', 'campaign', 'adset'].includes(normalizedLevel)) {
                throw new Error('Nível inválido. Use account, campaign ou adset.');
            }

            dailyInsights = await fetchMetaInsightsArray({
                graphBaseUrl: settings.graphBaseUrl,
                accessToken: integrationData.accessToken,
                entityId,
                level: normalizedLevel,
                startDate,
                endDate,
            });
            insights = aggregateInsightsArray(dailyInsights, startDate, endDate);
        } else {
            const selectedAdAccountIds = Array.isArray(integrationData.selectedAdAccountIds)
                ? integrationData.selectedAdAccountIds.map((item) => item.toString())
                : [];

            if (selectedAdAccountIds.length === 0) {
                throw new Error('Nenhuma conta de anúncio foi selecionada para esta empresa.');
            }

            const aggregatedDailyInsights = new Map();

            for (const adAccountId of selectedAdAccountIds) {
                const accountInsights = await fetchMetaInsightsArray({
                    graphBaseUrl: settings.graphBaseUrl,
                    accessToken: integrationData.accessToken,
                    entityId: adAccountId,
                    level: 'account',
                    startDate,
                    endDate,
                });
                mergeDailyInsightsCollections(
                    aggregatedDailyInsights,
                    accountInsights,
                    startDate,
                    endDate,
                );
            }

            dailyInsights = sortDailyInsights([...aggregatedDailyInsights.values()]);
            insights = aggregateInsightsArray(dailyInsights, startDate, endDate);
        }

        return res.status(200).json({
            status: 'success',
            insights,
            dailyInsights,
            companyId,
        });
    } catch (error) {
        logger.error('Erro em getCompanyMetaInsightsHttp', {
            message: formatMetaError(error),
            stack: error?.stack || null,
        });
        return res.status(500).json({
            status: 'error',
            message: formatMetaError(error),
        });
    }
});

// Endpoint para buscar insights (equivalente ao /dynamic_insights)
exports.getInsights_v2 = functions.https.onRequest(async (req, res) => {
    // Configura os headers de CORS para permitir requisições da Web
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Methods', 'POST');
    res.set('Access-Control-Allow-Headers', 'Content-Type');

    // Se for uma requisição OPTIONS (preflight), encerre aqui
    if (req.method === 'OPTIONS') {
        return res.status(204).send('');
    }

    // Log de informações básicas da requisição
    console.log("Request method:", req.method);
    console.log("Request headers:", req.headers);
    console.log("Raw body:", req.rawBody ? req.rawBody.toString() : "Nenhum rawBody");
    console.log("Initial parsed body:", req.body);

    // Se req.body estiver vazio mas req.rawBody existir, tenta fazer o parse manual
    if ((!req.body || Object.keys(req.body).length === 0) && req.rawBody) {
        try {
            req.body = JSON.parse(req.rawBody.toString());
            console.log("Parsed body from rawBody:", req.body);
        } catch (e) {
            console.error("Erro ao parsear rawBody:", e);
            return res.status(400).json({
                status: 'error',
                message: 'Corpo da requisição inválido'
            });
        }
    } else {
        console.log("Body já preenchido:", req.body);
    }

    try {
        console.log('Recebendo requisição para getInsights');

        // Obtém os parâmetros da requisição
        let {id, level, start_date, end_date} = req.body;
        console.log("Parâmetros recebidos:", {id, level, start_date, end_date});

        if (!id || !level || !start_date) {
            console.log('Parâmetros obrigatórios faltando:', req.body);
            return res.status(400).json({
                status: 'error',
                message: 'Parâmetros obrigatórios faltando'
            });
        }
        // Se end_date não for informado, usa start_date
        if (!end_date) {
            end_date = start_date;
            console.log("end_date não informado; usando start_date:", start_date);
        }

        if (!['account', 'campaign', 'adset'].includes(level.toLowerCase())) {
            console.log("Nível inválido:", level);
            return res.status(400).json({
                status: 'error',
                message: 'Nível inválido. Valores permitidos: account, campaign, adset'
            });
        }

        console.log("Parâmetros validados:", {start_date, end_date});

        // Busca as configurações (como base URL e access token)
        const docRef = admin.firestore().collection(META_CONFIG.collection).doc(META_CONFIG.docId);
        const doc = await docRef.get();
        if (!doc.exists) {
            console.log("Documento de configuração não encontrado");
            return res.status(500).json({
                status: 'error',
                message: 'Configuração da API não encontrada'
            });
        }
        const metaData = doc.data();
        console.log("META_CONFIG:", metaData);

        if (!metaData.access_token) {
            console.log("Access Token está ausente.");
            return res.status(400).json({
                status: 'error',
                code: 'MISSING_ACCESS_TOKEN',
                message: 'Access Token está ausente. Por favor, tente novamente mais tarde.'
            });
        }

        // Realiza a requisição para a API da Meta usando o intervalo de datas fornecido
        const response = await axios.get(
            `${metaData[META_CONFIG.fields.baseUrl]}/${id}/insights`,
            {
                params: {
                    access_token: metaData.access_token,
                    fields:
                        'reach,cpm,impressions,inline_link_clicks,cost_per_inline_link_click,clicks,cost_per_conversion,conversions,cpc,inline_post_engagement,spend,date_start,date_stop',
                    time_range: JSON.stringify({since: start_date, until: end_date}),
                    time_increment: 1,
                    level: level.toLowerCase()
                }
            }
        );

        console.log("Resposta da API da Meta:", response.data);

        // Se a API retornar insights (array com pelo menos 1 item)
        if (
            response.data &&
            response.data.data &&
            Array.isArray(response.data.data) &&
            response.data.data.length > 0
        ) {
            const insightsArray = response.data.data;

            // Agrega os dados ignorando os campos de data
            const aggregatedInsights = insightsArray.reduce((acc, insight) => {
                Object.keys(insight).forEach((key) => {
                    if (key === 'date_start' || key === 'date_stop') return;
                    const value = insight[key];
                    const numValue = parseFloat(value);
                    if (!isNaN(numValue)) {
                        acc[key] = (acc[key] || 0) + numValue;
                    } else {
                        if (!(key in acc)) {
                            acc[key] = value;
                        }
                    }
                });
                return acc;
            }, {});

            // Sobrescreve as datas com os valores recebidos na requisição
            aggregatedInsights.date_start = start_date;
            aggregatedInsights.date_stop = end_date;

            return res.json({
                status: 'success',
                data: {
                    insights: [aggregatedInsights]
                }
            });
        } else {
            // Se nenhum insight for encontrado, retorna métricas zeradas com as datas informadas
            console.log("Nenhum insight encontrado. Retornando objeto vazio com as datas selecionadas.");
            const emptyInsights = {
                reach: 0,
                cpm: 0,
                impressions: 0,
                inline_link_clicks: 0,
                cost_per_inline_link_click: 0,
                clicks: 0,
                cost_per_conversion: 0,
                conversions: 0,
                cpc: 0,
                inline_post_engagement: 0,
                spend: 0,
                date_start: start_date,
                date_stop: end_date
            };
            return res.json({
                status: 'success',
                data: {
                    insights: [emptyInsights]
                }
            });
        }
    } catch (error) {
        console.error("Erro completo:", {
            code: error.response?.status,
            data: error.response?.data,
            message: error.message
        });
        const statusCode = error.response?.status || 500;
        const errorMessage = error.response?.data?.error?.message || 'Erro interno';
        return res.status(statusCode).json({
            status: 'error',
            code: error.response?.data?.error?.code || 'UNKNOWN_ERROR',
            message: errorMessage
        });
    }
});

// Helper para sanitizar dados da Meta
const sanitizeMetaData = (data) => {
    return Object.entries(data).reduce((acc, [key, value]) => {
        // Converter tipos incompatíveis com Firestore
        if (value instanceof Object && !(value instanceof Array)) {
            acc[key] = sanitizeMetaData(value);
        } else if (value !== undefined && value !== null) {
            acc[key] = value;
        }
        return acc;
    }, {});
};

exports.zApiWebhook = onRequest(async (req, res) => {
    try {
        logger.info("Recebido webhook da Z-API:", req.body);
        const data = req.body;

        // Processa somente se for callback de mensagem recebida
        if (data && data.type === "ReceivedCallback") {
            // "phone" é usado como chatId
            const chatId = data.phone;

            // Determina o nome do chat: usa data.chatName se disponível, senão data.senderName, senão o chatId
            const chatName = data.chatName || data.senderName || chatId;

            // Define o conteúdo e o tipo da mensagem conforme os campos disponíveis
            let messageContent = "";
            let messageType = "text";
            if (data.text && data.text.message) {
                messageContent = data.text.message;
                messageType = "text";
            } else if (data.audio && data.audio.audioUrl) {
                messageContent = data.audio.audioUrl;
                messageType = "audio";
            } else if (data.image && data.image.imageUrl) {
                messageContent = data.image.imageUrl;
                messageType = "image";
            } else if (data.video && data.video.videoUrl) {
                messageContent = data.video.videoUrl;
                messageType = "video";
            } if (data.sticker && data.sticker.stickerUrl) {
                messageContent = data.sticker.stickerUrl;
                messageType = "sticker";
            }

            // Converte o campo "momment" (milissegundos) para um horário formatado "HH:MM"
            let formattedTime = "";
            if (data.momment) {
                const dateObj = new Date(data.momment);
                const hours = dateObj.getHours().toString().padStart(2, '0');
                const minutes = dateObj.getMinutes().toString().padStart(2, '0');
                formattedTime = `${hours}:${minutes}`;
            } else {
                const now = new Date();
                formattedTime = `${now.getHours().toString().padStart(2, '0')}:${now.getMinutes().toString().padStart(2, '0')}`;
            }

            // Sender e foto: para grupos, utiliza participantPhone; caso contrário, usa phone
            const sender = data.participantPhone || data.phone;
            const senderName = data.senderName || "";
            const senderPhoto = data.senderPhoto || data.photo || "";

            const chatDocRef = admin.firestore().collection("whatsappChats").doc(chatId);
            const msgDocRef = chatDocRef.collection("messages").doc();

            // Salva a mensagem recebida
            await msgDocRef.set({
                content: messageContent,
                type: messageType,
                timestamp: admin.firestore.FieldValue.serverTimestamp(),
                fromMe: data.fromMe === true,
                sender: sender,
                senderName: senderName,
                senderPhoto: senderPhoto,
            });

            // Atualiza o documento do chat com as informações úteis
            const updateData = {
                chatId: chatId,
                name: chatName,
                contactPhoto: senderPhoto,
                lastMessage: messageContent,
                lastMessageTime: formattedTime,
                type: messageType,  // <-- Adiciona aqui o tipo da mensagem
                timestamp: admin.firestore.FieldValue.serverTimestamp(),
            };
            if (data.fromMe !== true) {
                updateData.unreadCount = admin.firestore.FieldValue.increment(1);
            }
            await chatDocRef.set(updateData, { merge: true });
        }

        res.status(200).send("OK");
    } catch (error) {
        logger.error("Erro no webhook Z-API:", error);
        res.status(500).send("Erro interno");
    }
});

exports.sendMessage = onRequest(async (req, res) => {
    // Cabeçalhos CORS
    res.set("Access-Control-Allow-Origin", "*");
    res.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    res.set("Access-Control-Allow-Headers", "Content-Type");

    if (req.method === "OPTIONS") {
        return res.status(204).send("");
    }

    logger.info("sendMessage function called", { method: req.method, body: req.body });

    // Se o payload tiver um campo "type", trata-se de callback – ignora
    if (req.body.type) {
        logger.warn("Ignorando payload de callback", { type: req.body.type });
        return res.status(200).send("Callback ignorado");
    }

    if (req.method !== "POST") {
        logger.warn("Método não permitido", { method: req.method });
        return res.status(405).send("Method Not Allowed");
    }

    try {
        // Espera os seguintes campos: chatId, message (legenda para mídias), fileType e fileData
        const { chatId, message, fileType, fileData, clientMessageId } = req.body;
        if (!chatId || (!message && !fileData)) {
            logger.warn("Parâmetros ausentes", { chatId, message, fileData, clientMessageId });
            return res.status(400).send("Faltam parâmetros");
        }

        // Idempotência: gera um identificador único se não fornecido
        const uniqueId = clientMessageId || `${chatId}_${Date.now()}`;

        // Recupera as variáveis de ambiente
        const instanceId = process.env.ZAPI_ID;
        const token = process.env.ZAPI_TOKEN;
        const clientToken = process.env.ZAPI_CLIENT_TOKEN;
        if (!instanceId || !token) {
            logger.error("Variáveis de ambiente ZAPI_ID ou ZAPI_TOKEN não definidas");
            return res.status(500).send("Configuração do backend incorreta");
        }
        if (!clientToken) {
            logger.error("Variável de ambiente ZAPI_CLIENT_TOKEN não definida");
            return res.status(500).send("Client-Token não definido na configuração do backend");
        }
        logger.info("Valores das variáveis de ambiente", { instanceId, token, clientToken });

        // Define o endpoint e payload com base no fileType
        let endpoint = "";
        let payload = {};
        if (fileType === "image") {
            endpoint = "/send-image";
            // Se o fileData não contiver o prefixo "data:image", adiciona-o (assumindo JPEG; adapte conforme necessário)
            let imageData = fileData;
            if (!fileData.startsWith("data:image/")) {
                imageData = "data:image/jpeg;base64," + fileData;
            }
            payload = { phone: chatId, image: imageData, message: message };
        } else if (fileType === "audio") {
            endpoint = "/send-audio";
            // Se o fileData não iniciar com "data:audio/", adicione o prefixo (aqui assumimos audio/mp4; ajuste se necessário)
            let audioData = fileData;
            if (!fileData.startsWith("data:audio/")) {
                audioData = "data:audio/mp4;base64," + fileData;
            }
            payload = { phone: chatId, audio: audioData, message: message };
        } else if (fileType === "video") {
            endpoint = "/send-video";
            payload = { phone: chatId, video: fileData, message: message };
        } else {
            endpoint = "/send-text";
            payload = { phone: chatId, message: message };
        }

        const zApiUrl = `https://api.z-api.io/instances/${instanceId}/token/${token}${endpoint}`;
        logger.info("Enviando mensagem via Z-API", { url: zApiUrl, chatId, payload });

        const zApiResponse = await axios.post(
            zApiUrl,
            payload,
            {
                headers: {
                    "Content-Type": "application/json",
                    "Client-Token": clientToken
                }
            }
        );
        logger.info("Resposta da Z-API", { data: zApiResponse.data });

        const chatDocRef = admin.firestore().collection("whatsappChats").doc(chatId);

        if (clientMessageId) {
            const existingMessages = await chatDocRef
                .collection("messages")
                .where("clientMessageId", "==", uniqueId)
                .get();
            if (!existingMessages.empty) {
                logger.warn("Mensagem duplicada detectada", { clientMessageId: uniqueId });
                return res.status(200).send(zApiResponse.data);
            }
        }

        // Prepara os dados para salvar no Firestore
        let firestoreData = {
            timestamp: admin.firestore.FieldValue.serverTimestamp(),
            fromMe: true,
            sender: zApiResponse.data.sender || null,
            clientMessageId: uniqueId,
            type: (fileType && fileType !== "text") ? fileType : "text",
        };

        if (fileType && fileType !== "text") {
            firestoreData.content = fileData; // Salva o valor original (sem prefixo) ou, se preferir, o imageData
            firestoreData.caption = message;   // Legenda
        } else {
            firestoreData.content = message;
        }

        await chatDocRef.collection("messages").add(firestoreData);

        await chatDocRef.set({
            chatId: chatId,
            lastMessage: (fileType && fileType !== "text" && message) ? message : firestoreData.content,
            lastMessageTime: admin.firestore.FieldValue.serverTimestamp(),
            type: firestoreData.type, // <-- Aqui o type que você definiu em firestoreData
            timestamp: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true });

        return res.status(200).send(zApiResponse.data);
    } catch (error) {
        logger.error("Erro ao enviar mensagem:", error.response ? error.response.data : error);
        return res
            .status(500)
            .send(error.response ? error.response.data : error.toString());
    }
});

exports.deleteMessage = functions.https.onRequest(async (req, res) => {
    // Configura CORS
    res.set("Access-Control-Allow-Origin", "*");
    res.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    res.set("Access-Control-Allow-Headers", "Content-Type");

    if (req.method === "OPTIONS") {
        return res.status(204).send("");
    }

    functions.logger.info("deleteMessage function called", {
        method: req.method,
        body: req.body,
    });

    if (req.method !== "POST") {
        functions.logger.warn("Método não permitido", { method: req.method });
        return res.status(405).send("Method Not Allowed");
    }

    try {
        // Aqui, basta termos chatId e docId (ID do documento no Firestore)
        const { chatId, docId } = req.body;

        if (!chatId || !docId) {
            functions.logger.warn("Parâmetros ausentes", { chatId, docId });
            return res.status(400).send("Faltam parâmetros para deletar a mensagem (chatId e docId)");
        }

        // Remove o documento do Firestore
        await admin
            .firestore()
            .collection("whatsappChats")
            .doc(chatId)
            .collection("messages")
            .doc(docId)
            .delete();

        functions.logger.info("Mensagem excluída localmente com sucesso", { chatId, docId });
        return res.status(200).send({ success: true });
    } catch (error) {
        functions.logger.error("Erro ao deletar mensagem:", error);
        return res.status(500).send(error.toString());
    }
});

exports.sendMeetingRequestToSQS = onRequest(async (req, res) => {
    // Configura CORS
    res.set("Access-Control-Allow-Origin", "*");
    res.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    res.set("Access-Control-Allow-Headers", "Content-Type");

    if (req.method === "OPTIONS") {
        return res.status(204).send("");
    }

    try {
        // Apenas aceitar POST
        if (req.method !== "POST") {
            console.log("[sendMeetingRequestToSQS] Método não permitido:", req.method); // ADICIONADO
            return res.status(405).send("Método não permitido");
        }

        console.log("[sendMeetingRequestToSQS] Requisição recebida com body:", req.body); // ADICIONADO

        // Extraia os dados do corpo da requisição
        const { motivo, assunto, dataReuniao, nomeEmpresa, tipoSolicitacao, createdAt } = req.body;

        // Validação simples
        if (!motivo || !dataReuniao || !nomeEmpresa || !tipoSolicitacao) {
            console.log("[sendMeetingRequestToSQS] Campos obrigatórios ausentes no body."); // ADICIONADO
            return res.status(400).json({ error: "Campos obrigatórios ausentes" });
        }

        // Constrói o payload para enviar ao SQS
        const payload = {
            motivo,
            assunto,
            dataReuniao,
            nomeEmpresa,
            tipoSolicitacao,
            createdAt: createdAt || new Date().toISOString(),
        };

        console.log("[sendMeetingRequestToSQS] Payload construído:", payload); // ADICIONADO

        // Parâmetros para enviar a mensagem para o SQS
        const params = {
            MessageBody: JSON.stringify(payload),
            QueueUrl: process.env.AWS_QUEUE_URL,
        };

        console.log("[sendMeetingRequestToSQS] Enviando mensagem à fila SQS:", params.QueueUrl); // ADICIONADO

        // Cria o comando e envia a mensagem
        const command = new SendMessageCommand(params);
        const result = await sqsClient.send(command);

        console.log("[sendMeetingRequestToSQS] Conexão com SQS bem-sucedida!"); // ADICIONADO
        console.log("[sendMeetingRequestToSQS] Mensagem enviada ao SQS. Result:", result); // ADICIONADO
        console.log("[sendMeetingRequestToSQS] Payload enviado:", payload); // ADICIONADO

        return res.status(200).json({
            message: "Dados enviados para o SQS com sucesso",
            result: result,
            payload: payload,
        });
    } catch (error) {
        console.error("[sendMeetingRequestToSQS] Erro ao enviar dados para o SQS:", error);
        return res.status(500).json({ error: "Erro interno ao enviar dados para o SQS" });
    }
});
