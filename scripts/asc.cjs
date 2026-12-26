#!/usr/bin/env node
// App Store Connect API yardımcısı (bağımlılık yok; Node 18+).
// Ortam değişkenleri: ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY (.p8 içeriği), BUNDLE_ID.
//
// Komutlar:
//   node scripts/asc.js ensure-app
//       Bundle ID kayıtlı değilse kaydeder; App Store Connect'te uygulama kaydı yoksa açıklayıcı bir hatayla durur.
//       GITHUB_OUTPUT'a app_id yazar.
//   node scripts/asc.js next-build-number <appId> [enAz]
//       App Store Connect'teki en yüksek build numarası + 1 (ya da enAz, hangisi büyükse). GITHUB_OUTPUT'a build_number yazar.
//   node scripts/asc.js profile <sertifikaSeriNo> <profilAdı>
//       Bu bundle ID + dağıtım sertifikası için App Store provisioning profilini bulur ya da oluşturur,
//       ~/Library/MobileDevice/Provisioning Profiles altına kurar. GITHUB_OUTPUT'a profile_name ve profile_uuid yazar.
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const API = 'https://api.appstoreconnect.apple.com';

function env(name) {
  const v = (process.env[name] || '').trim();
  if (!v) fail(`${name} ortam değişkeni boş. İlgili GitHub secret'ı eklendi mi?`);
  return v;
}

function fail(msg) {
  console.error(`::error::${msg}`);
  process.exit(1);
}

function output(key, value) {
  console.log(`${key}=${value}`);
  if (process.env.GITHUB_OUTPUT) fs.appendFileSync(process.env.GITHUB_OUTPUT, `${key}=${value}\n`);
}

function privateKey() {
  let raw = env('ASC_PRIVATE_KEY').replace(/^["']|["']$/g, '');
  raw = raw.replace(/\\n/g, '\n').trim() + '\n';
  return raw;
}

function token() {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg: 'ES256', kid: env('ASC_KEY_ID'), typ: 'JWT' });
  const body = b64({ iss: env('ASC_ISSUER_ID'), iat: now, exp: now + 15 * 60, aud: 'appstoreconnect-v1' });
  const sig = crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key: privateKey(), dsaEncoding: 'ieee-p1363' });
  return `${head}.${body}.${sig.toString('base64url')}`;
}

async function api(method, url, body) {
  const res = await fetch(url.startsWith('http') ? url : API + url, {
    method,
    headers: { Authorization: `Bearer ${token()}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  if (!res.ok) {
    let detail = text;
    try {
      detail = JSON.parse(text).errors.map((e) => `${e.title}: ${e.detail}`).join(' | ');
    } catch {}
    const err = new Error(`${method} ${url} -> ${res.status} ${detail}`);
    err.status = res.status;
    throw err;
  }
  return text ? JSON.parse(text) : {};
}

async function findBundleId(identifier) {
  const r = await api('GET', `/v1/bundleIds?filter[identifier]=${encodeURIComponent(identifier)}&limit=200`);
  return r.data.find((b) => b.attributes.identifier === identifier);
}

// Registers the app's and its extensions' bundle IDs; "id+groups" also turns on the App Groups capability.
async function ensureIds(specs) {
  for (const spec of specs) {
    const [identifier, groups] = spec.split('+');
    let bid = await findBundleId(identifier);
    if (!bid) {
      const r = await api('POST', '/v1/bundleIds', {
        data: { type: 'bundleIds', attributes: { identifier, name: identifier.replace(/\./g, ' '), platform: 'IOS' } },
      });
      bid = r.data;
      console.log(`registered ${identifier}`);
    } else console.log(`already registered ${identifier}`);
    if (!groups) continue;
    const caps = await api('GET', `/v1/bundleIds/${bid.id}/bundleIdCapabilities`);
    if (caps.data.some((c) => c.attributes.capabilityType === 'APP_GROUPS')) continue;
    await api('POST', '/v1/bundleIdCapabilities', {
      data: {
        type: 'bundleIdCapabilities',
        attributes: { capabilityType: 'APP_GROUPS' },
        relationships: { bundleId: { data: { type: 'bundleIds', id: bid.id } } },
      },
    });
    console.log(`App Groups on for ${identifier}`);
  }
}

async function ensureApp() {
  const bundleId = env('BUNDLE_ID');
  let bid = await findBundleId(bundleId);
  if (!bid) {
    console.log(`Bundle ID ${bundleId} kayıtlı değil, kaydediliyor...`);
    try {
      const r = await api('POST', '/v1/bundleIds', {
        data: { type: 'bundleIds', attributes: { identifier: bundleId, name: bundleId.replace(/\./g, ' '), platform: 'IOS' } },
      });
      bid = r.data;
      console.log(`✓ Bundle ID kaydedildi (${bid.id}).`);
    } catch (e) {
      fail(`Bundle ID ${bundleId} kaydedilemedi (${e.message}). Apple Developer > Identifiers bölümünden elle kaydedin.`);
    }
  } else {
    console.log(`✓ Bundle ID ${bundleId} kayıtlı (${bid.id}).`);
  }

  const apps = await api('GET', `/v1/apps?filter[bundleId]=${encodeURIComponent(bundleId)}&limit=200`);
  const app = apps.data.find((a) => a.attributes.bundleId === bundleId);
  if (!app) {
    fail(
      `App Store Connect'te ${bundleId} için uygulama kaydı yok. App Store Connect > Uygulamalar > + > Yeni Uygulama ` +
        `ile iOS uygulaması oluşturun (Bundle ID: ${bundleId}), sonra iş akışını yeniden çalıştırın.`
    );
  }
  console.log(`✓ Uygulama kaydı bulundu: ${app.attributes.name} (${app.id})`);
  output('app_id', app.id);
}

async function nextBuildNumber(appId, atLeast) {
  let max = 0;
  let url = `/v1/builds?filter[app]=${appId}&limit=200&fields[builds]=version`;
  while (url) {
    const r = await api('GET', url);
    for (const b of r.data) {
      const n = parseInt(b.attributes.version, 10);
      if (Number.isFinite(n) && n > max) max = n;
    }
    url = r.links && r.links.next;
  }
  const next = Math.max(max + 1, parseInt(atLeast || '1', 10) || 1);
  console.log(`App Store Connect'teki en yüksek build numarası: ${max}; yeni: ${next}`);
  output('build_number', next);
}

const normSerial = (s) => String(s).toUpperCase().replace(/[^0-9A-F]/g, '').replace(/^0+/, '');

async function profile(serial, profileName) {
  const bundleId = env('BUNDLE_ID');
  const bid = await findBundleId(bundleId);
  if (!bid) fail(`Bundle ID ${bundleId} bulunamadı.`);

  const certs = await api('GET', '/v1/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=200');
  const cert = certs.data.find((c) => normSerial(c.attributes.serialNumber) === normSerial(serial));
  if (!cert) {
    fail(
      `BUILD_CERTIFICATE_BASE64 içindeki sertifika (seri ${serial}) bu hesabın geçerli dağıtım sertifikaları arasında yok. ` +
        `Süresi dolmuş ya da iptal edilmiş olabilir.`
    );
  }
  console.log(`✓ Dağıtım sertifikası: ${cert.attributes.name} (${cert.id}), bitiş ${cert.attributes.expirationDate}`);

  const existing = await api(
    'GET',
    `/v1/profiles?filter[name]=${encodeURIComponent(profileName)}&filter[profileType]=IOS_APP_STORE&include=bundleId,certificates&limit=50`
  );
  let prof = existing.data.find((p) => {
    const certIds = ((p.relationships.certificates || {}).data || []).map((c) => c.id);
    const pBundle = ((p.relationships.bundleId || {}).data || {}).id;
    return p.attributes.profileState === 'ACTIVE' && pBundle === bid.id && certIds.includes(cert.id);
  });

  if (prof) {
    console.log(`✓ Mevcut profil kullanılıyor: ${prof.attributes.name} (${prof.attributes.uuid})`);
  } else {
    for (const p of existing.data) {
      console.log(`Eski/uyumsuz profil siliniyor: ${p.attributes.name} (${p.id})`);
      await api('DELETE', `/v1/profiles/${p.id}`);
    }
    const r = await api('POST', '/v1/profiles', {
      data: {
        type: 'profiles',
        attributes: { name: profileName, profileType: 'IOS_APP_STORE' },
        relationships: {
          bundleId: { data: { type: 'bundleIds', id: bid.id } },
          certificates: { data: [{ type: 'certificates', id: cert.id }] },
        },
      },
    });
    prof = r.data;
    console.log(`✓ Yeni profil oluşturuldu: ${prof.attributes.name} (${prof.attributes.uuid})`);
  }

  const dirs = [
    path.join(os.homedir(), 'Library', 'MobileDevice', 'Provisioning Profiles'),
    path.join(os.homedir(), 'Library', 'Developer', 'Xcode', 'UserData', 'Provisioning Profiles'),
  ];
  const content = Buffer.from(prof.attributes.profileContent, 'base64');
  for (const d of dirs) {
    fs.mkdirSync(d, { recursive: true });
    fs.writeFileSync(path.join(d, `${prof.attributes.uuid}.mobileprovision`), content);
  }
  output('profile_name', prof.attributes.name);
  output('profile_uuid', prof.attributes.uuid);
}

// TestFlight crash reports of the last builds, encrypted for the given public key (base64 DER): CI logs and files of a
// public repository can be read by anyone. The tester's name and address are never asked for.
async function crashes(publicKey, file) {
  const app = (await api('GET', `/v1/apps?filter[bundleId]=${encodeURIComponent(env('BUNDLE_ID'))}`)).data[0];
  const r = await api('GET', `/v1/apps/${app.id}/betaFeedbackCrashSubmissions?limit=10&sort=-createdDate&include=build`
    + '&fields[betaFeedbackCrashSubmissions]=createdDate,comment,deviceModel,osVersion,appUptimeInMilliseconds,build&fields[builds]=version');
  const out = [];
  for (const c of r.data) {
    const log = await api('GET', `/v1/betaFeedbackCrashSubmissions/${c.id}/crashLog`).catch((e) => ({ error: e.message }));
    const build = (r.included || []).find((b) => b.id === c.relationships?.build?.data?.id);
    out.push({ ...c.attributes, build: build?.attributes.version, log: log.data?.attributes.logText || log.error });
  }
  const shots = await api('GET', `/v1/apps/${app.id}/betaFeedbackScreenshotSubmissions?limit=10&sort=-createdDate`
    + '&fields[betaFeedbackScreenshotSubmissions]=createdDate,comment,deviceModel,osVersion').catch((e) => ({ data: [], error: e.message }));
  for (const c of shots.data) out.push({ ...c.attributes, kind: 'feedback' });
  console.log(`${r.data.length} crashes, ${shots.data.length} other feedback ${shots.error || ''}`);
  const key = crypto.randomBytes(32), iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv('aes-256-gcm', key, iv);
  const data = Buffer.concat([c.update(JSON.stringify(out)), c.final()]);
  const pub = crypto.createPublicKey({ key: Buffer.from(publicKey, 'base64'), format: 'der', type: 'spki' });
  fs.writeFileSync(file, JSON.stringify({
    key: crypto.publicEncrypt({ key: pub, oaepHash: 'sha256' }, key).toString('base64'),
    iv: iv.toString('base64'), tag: c.getAuthTag().toString('base64'), data: data.toString('base64'),
  }));
}

// What the store record still lacks. Prints no names, addresses or phone numbers: the log is public.
async function storeState() {
  const app = (await api('GET', `/v1/apps?filter[bundleId]=${encodeURIComponent(env('BUNDLE_ID'))}`)).data[0];
  const show = async (label, url, f) => {
    try { const r = await api('GET', url); console.log(label, JSON.stringify(f(r))); } catch (e) { console.log(label, 'ERR', e.message.slice(0, 200)); }
  };
  console.log('app', app.id, JSON.stringify({ name: app.attributes.name, locale: app.attributes.primaryLocale, rights: app.attributes.contentRightsDeclaration }));
  const vs = (await api('GET', `/v1/apps/${app.id}/appStoreVersions?include=build,appStoreReviewDetail`));
  for (const v of vs.data) {
    console.log('version', v.id, JSON.stringify({ v: v.attributes.versionString, state: v.attributes.appStoreState, release: v.attributes.releaseType, copyright: v.attributes.copyright, build: v.relationships.build?.data?.id, review: !!v.relationships.appStoreReviewDetail?.data }));
    await show('  texts', `/v1/appStoreVersions/${v.id}/appStoreVersionLocalizations`, (r) => r.data.map((l) => [l.attributes.locale, (l.attributes.description || '').length, l.attributes.keywords, !!l.attributes.supportUrl]));
  }
  const infos = (await api('GET', `/v1/apps/${app.id}/appInfos?include=primaryCategory`)).data;
  for (const i of infos) {
    console.log('info', i.id, i.attributes.appStoreState, i.attributes.appStoreAgeRating, i.relationships.primaryCategory?.data?.id);
    await show('  names', `/v1/appInfos/${i.id}/appInfoLocalizations`, (r) => r.data.map((l) => [l.attributes.locale, l.attributes.name, l.attributes.subtitle, l.attributes.privacyPolicyUrl]));
  }
  await show('iap', `/v1/apps/${app.id}/inAppPurchasesV2`, (r) => r.data.map((p) => [p.id, p.attributes.productId, p.attributes.state]));
  for (const p of (await api('GET', `/v1/apps/${app.id}/inAppPurchasesV2`)).data) {
    console.log('  iap', p.attributes.name, p.attributes.inAppPurchaseType, 'family', p.attributes.familySharable);
    await show('  iap texts', `/v2/inAppPurchases/${p.id}/inAppPurchaseLocalizations`, (r) => r.data.map((l) => [l.attributes.locale, l.attributes.name, l.attributes.description]));
    await show('  iap price', `/v1/inAppPurchasePriceSchedules/${p.id}/manualPrices?include=inAppPurchasePricePoint,territory`, (r) => (r.included || []).map((x) => x.attributes.customerPrice || x.id));
    await show('  iap countries', `/v1/inAppPurchaseAvailabilities/${p.id}/availableTerritories`, (r) => r.data.map((t) => t.id));
    await show('  iap picture', `/v2/inAppPurchases/${p.id}/appStoreReviewScreenshot`, (r) => r.data?.attributes.assetDeliveryState?.state);
  }
  await show('price', `/v1/apps/${app.id}/appPriceSchedule`, (r) => r.data?.id);
  await show('countries', `/v1/apps/${app.id}/appAvailabilityV2`, (r) => r.data?.id);
  await show('submissions', `/v1/reviewSubmissions?filter[app]=${app.id}`, (r) => r.data.map((s) => s.attributes.state));
  await show('builds', `/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=3`, (r) => r.data.map((b) => [b.attributes.version, b.attributes.processingState, b.attributes.usesNonExemptEncryption]));
}

// Fills the App Store record from store/listing.json: texts, category, age rating, price, country, Pro and pictures.
// Submits nothing. Can be run again: what exists is updated. The review contact is copied from an earlier app of the
// same account and never printed. `only` limits the run to steps whose name starts with it, e.g. 'Pro'.
async function storeSetup(buildNumber, contactApp, only = '') {
  const { texts, iap, review } = JSON.parse(fs.readFileSync('store/listing.json', 'utf8'));
  const rel = (type, id) => ({ data: { type, id } });
  const app = (await api('GET', `/v1/apps?filter[bundleId]=${encodeURIComponent(env('BUNDLE_ID'))}`)).data[0].id;
  const version = (await api('GET', `/v1/apps/${app}/appStoreVersions`)).data.find((v) => v.attributes.appStoreState === 'PREPARE_FOR_SUBMISSION');
  const info = (await api('GET', `/v1/apps/${app}/appInfos`)).data.find((i) => i.attributes.appStoreState === 'PREPARE_FOR_SUBMISSION');
  if (!version || !info) fail('No version in preparation.');
  const problems = [];
  const step = async (name, f) => {
    if (!name.startsWith(only)) return;
    try { await f(); console.log(`ok   ${name}`); } catch (e) { problems.push(name); console.log(`FAIL ${name}: ${e.message.slice(0, 600)}`); }
  };
  const page = 'https://github.com/heyobi/gigsieve';
  await step('app', () => api('PATCH', `/v1/apps/${app}`, { data: { type: 'apps', id: app, attributes: { contentRightsDeclaration: 'DOES_NOT_USE_THIRD_PARTY_CONTENT' } } }));
  await step('category', () => api('PATCH', `/v1/appInfos/${info.id}`, { data: { type: 'appInfos', id: info.id, relationships: { primaryCategory: rel('appCategories', 'PRODUCTIVITY'), secondaryCategory: rel('appCategories', 'BUSINESS') } } }));
  await step('version', () => api('PATCH', `/v1/appStoreVersions/${version.id}`, { data: { type: 'appStoreVersions', id: version.id, attributes: { versionString: '1.0.0', copyright: '2026 heyobi', releaseType: 'AFTER_APPROVAL' } } }));
  for (const [locale, t] of Object.entries(texts)) {
    await step(`name ${locale}`, async () => {
      const a = { name: t.name, subtitle: t.subtitle, privacyPolicyUrl: `${page}/blob/main/PRIVACY.md` };
      const l = (await api('GET', `/v1/appInfos/${info.id}/appInfoLocalizations`)).data.find((x) => x.attributes.locale === locale);
      if (l) await api('PATCH', `/v1/appInfoLocalizations/${l.id}`, { data: { type: 'appInfoLocalizations', id: l.id, attributes: a } });
      else await api('POST', '/v1/appInfoLocalizations', { data: { type: 'appInfoLocalizations', attributes: { locale, ...a }, relationships: { appInfo: rel('appInfos', info.id) } } });
    });
    await step(`text ${locale}`, async () => {
      const a = { description: t.description, keywords: t.keywords, promotionalText: t.promo, supportUrl: `${page}/issues`, marketingUrl: page };
      const l = (await api('GET', `/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`)).data.find((x) => x.attributes.locale === locale);
      if (l) await api('PATCH', `/v1/appStoreVersionLocalizations/${l.id}`, { data: { type: 'appStoreVersionLocalizations', id: l.id, attributes: a } });
      else await api('POST', '/v1/appStoreVersionLocalizations', { data: { type: 'appStoreVersionLocalizations', attributes: { locale, ...a }, relationships: { appStoreVersion: rel('appStoreVersions', version.id) } } });
    });
  }
  await step('age rating', async () => {
    const d = (await api('GET', `/v1/appInfos/${info.id}/ageRatingDeclaration`)).data;
    const a = {};
    for (const k of ['alcoholTobaccoOrDrugUseOrReferences', 'contests', 'gamblingSimulated', 'gunsOrOtherWeapons', 'horrorOrFearThemes', 'matureOrSuggestiveThemes', 'medicalOrTreatmentInformation', 'profanityOrCrudeHumor', 'sexualContentGraphicAndNudity', 'sexualContentOrNudity', 'violenceCartoonOrFantasy', 'violenceRealistic', 'violenceRealisticProlongedGraphicOrSadistic']) a[k] = 'NONE';
    for (const k of ['gambling', 'unrestrictedWebAccess', 'lootBox', 'messagingAndChat', 'parentalControls', 'ageAssurance', 'userGeneratedContent', 'advertising', 'healthOrWellnessTopics', 'socialMedia', 'datingAndRelationships', 'sharedLocation']) if (k in d.attributes) a[k] = false;
    await api('PATCH', `/v1/ageRatingDeclarations/${d.id}`, { data: { type: 'ageRatingDeclarations', id: d.id, attributes: a } });
  });
  await step('free app', async () => {
    const pts = (await api('GET', `/v1/apps/${app}/appPricePoints?filter[territory]=USA&limit=5`)).data;
    const free = pts.find((x) => Number(x.attributes.customerPrice) === 0);
    await api('POST', '/v1/appPriceSchedules', {
      data: { type: 'appPriceSchedules', relationships: { app: rel('apps', app), baseTerritory: rel('territories', 'USA'), manualPrices: { data: [{ type: 'appPrices', id: '${p}' }] } } },
      included: [{ type: 'appPrices', id: '${p}', attributes: { startDate: null }, relationships: { appPricePoint: rel('appPricePoints', free.id) } }],
    });
  });
  await step('United States only', async () => {
    if (await api('GET', `/v1/apps/${app}/appAvailabilityV2`).catch(() => null)) return;
    const all = (await api('GET', '/v1/territories?limit=200')).data.map((t) => t.id);
    await api('POST', '/v2/appAvailabilities', {
      data: { type: 'appAvailabilities', attributes: { availableInNewTerritories: false }, relationships: { app: rel('apps', app), territoryAvailabilities: { data: all.map((t) => ({ type: 'territoryAvailabilities', id: `\${${t}}` })) } } },
      included: all.map((t) => ({ type: 'territoryAvailabilities', id: `\${${t}}`, attributes: { available: t === 'USA' }, relationships: { territory: rel('territories', t) } })),
    });
  });
  const upload = async (type, file, relationships, name) => {
    const bytes = fs.readFileSync(file);
    const r = (await api('POST', `/v1/${type}`, { data: { type, attributes: { fileName: name || path.basename(file), fileSize: bytes.length }, relationships } })).data;
    for (const o of r.attributes.uploadOperations) {
      const res = await fetch(o.url, { method: o.method, headers: Object.fromEntries(o.requestHeaders.map((h) => [h.name, h.value])), body: bytes.subarray(o.offset, o.offset + o.length) });
      if (!res.ok) throw new Error(`upload ${file} ${res.status}`);
    }
    await api('PATCH', `/v1/${type}/${r.id}`, { data: { type, id: r.id, attributes: { uploaded: true, sourceFileChecksum: crypto.createHash('md5').update(bytes).digest('hex') } } });
  };
  let pro;
  await step('Pro', async () => {
    const productId = `${env('BUNDLE_ID')}.pro`;
    pro = (await api('GET', `/v1/apps/${app}/inAppPurchasesV2`)).data.find((x) => x.attributes.productId === productId)
      || (await api('POST', '/v2/inAppPurchases', { data: { type: 'inAppPurchases', attributes: { name: 'Gigsieve Pro', productId, inAppPurchaseType: 'NON_CONSUMABLE', familySharable: false, reviewNote: iap.note }, relationships: { app: rel('apps', app) } } })).data;
  });
  if (pro) {
    await step('Pro texts', async () => {
      const have = (await api('GET', `/v2/inAppPurchases/${pro.id}/inAppPurchaseLocalizations`)).data;
      for (const [locale, t] of Object.entries(iap.texts)) {
        const l = have.find((x) => x.attributes.locale === locale);
        if (l) await api('PATCH', `/v1/inAppPurchaseLocalizations/${l.id}`, { data: { type: 'inAppPurchaseLocalizations', id: l.id, attributes: t } });
        else await api('POST', '/v1/inAppPurchaseLocalizations', { data: { type: 'inAppPurchaseLocalizations', attributes: { locale, ...t }, relationships: { inAppPurchaseV2: rel('inAppPurchases', pro.id) } } });
      }
    });
    await step(`Pro price ${iap.price}`, async () => {
      let url = `/v2/inAppPurchases/${pro.id}/pricePoints?filter[territory]=USA&limit=200`, point;
      while (url && !point) { const r = await api('GET', url); point = r.data.find((x) => x.attributes.customerPrice === iap.price); url = r.links?.next; }
      await api('POST', '/v1/inAppPurchasePriceSchedules', {
        data: { type: 'inAppPurchasePriceSchedules', relationships: { inAppPurchase: rel('inAppPurchases', pro.id), baseTerritory: rel('territories', 'USA'), manualPrices: { data: [{ type: 'inAppPurchasePrices', id: '${p}' }] } } },
        included: [{ type: 'inAppPurchasePrices', id: '${p}', attributes: { startDate: null }, relationships: { inAppPurchasePricePoint: rel('inAppPurchasePricePoints', point.id), inAppPurchaseV2: rel('inAppPurchases', pro.id) } }],
      });
    });
    await step('Pro country', () => api('POST', '/v1/inAppPurchaseAvailabilities', { data: { type: 'inAppPurchaseAvailabilities', attributes: { availableInNewTerritories: false }, relationships: { inAppPurchase: rel('inAppPurchases', pro.id), availableTerritories: { data: [{ type: 'territories', id: 'USA' }] } } } }));
    await step('Pro review picture', async () => {
      const old = await api('GET', `/v2/inAppPurchases/${pro.id}/appStoreReviewScreenshot`).catch(() => null);
      if (old?.data) return;
      await upload('inAppPurchaseAppStoreReviewScreenshots', 'store/pro-review.png', { inAppPurchaseV2: rel('inAppPurchases', pro.id) });
    });
  }
  await step('review contact and note', async () => {
    const mine = await api('GET', `/v1/appStoreVersions/${version.id}/appStoreReviewDetail`).catch(() => null);
    const v = (await api('GET', `/v1/apps/${contactApp}/appStoreVersions?limit=1&include=appStoreReviewDetail`));
    const c = (v.included || []).find((x) => x.type === 'appStoreReviewDetails').attributes;
    const a = { contactFirstName: c.contactFirstName, contactLastName: c.contactLastName, contactPhone: c.contactPhone, contactEmail: c.contactEmail, demoAccountRequired: false, notes: review };
    if (mine?.data) await api('PATCH', `/v1/appStoreReviewDetails/${mine.data.id}`, { data: { type: 'appStoreReviewDetails', id: mine.data.id, attributes: a } });
    else await api('POST', '/v1/appStoreReviewDetails', { data: { type: 'appStoreReviewDetails', attributes: a, relationships: { appStoreVersion: rel('appStoreVersions', version.id) } } });
  });
  await step('pictures', async () => {
    const loc = (await api('GET', `/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`)).data.find((x) => x.attributes.locale === 'en-US').id;
    for (const [dir, type] of [['iphone', 'APP_IPHONE_61'], ['ipad', 'APP_IPAD_PRO_3GEN_129'], ['duo', 'APP_IPHONE_DUO']]) {
      if (!fs.existsSync(`store/screens/${dir}`)) continue;
      const set = (await api('GET', `/v1/appStoreVersionLocalizations/${loc}/appScreenshotSets`)).data.find((x) => x.attributes.screenshotDisplayType === type)
        || (await api('POST', '/v1/appScreenshotSets', { data: { type: 'appScreenshotSets', attributes: { screenshotDisplayType: type }, relationships: { appStoreVersionLocalization: rel('appStoreVersionLocalizations', loc) } } })).data;
      for (const o of (await api('GET', `/v1/appScreenshotSets/${set.id}/appScreenshots`)).data) await api('DELETE', `/v1/appScreenshots/${o.id}`);
      for (const f of fs.readdirSync(`store/screens/${dir}`).sort()) await upload('appScreenshots', `store/screens/${dir}/${f}`, { appScreenshotSet: rel('appScreenshotSets', set.id) });
    }
  });
  if (buildNumber) await step(`build ${buildNumber}`, async () => {
    const b = (await api('GET', `/v1/builds?filter[app]=${app}&filter[version]=${buildNumber}`)).data[0];
    if (b?.attributes.processingState !== 'VALID') throw new Error('not ready');
    await api('PATCH', `/v1/appStoreVersions/${version.id}/relationships/build`, { data: { type: 'builds', id: b.id } });
  });
  if (problems.length) fail(`Not done: ${problems.join(', ')}`);
}

const [cmd, ...args] = process.argv.slice(2);
const commands = {
  'ensure-ids': () => ensureIds(args),
  'ensure-app': () => ensureApp(),
  'next-build-number': () => nextBuildNumber(args[0], args[1]),
  profile: () => profile(args[0], args[1]),
  crashes: () => crashes(args[0], args[1]),
  'store-state': () => storeState(),
  'store-setup': () => storeSetup(args[0], args[1], args[2]),
};
if (!commands[cmd]) fail(`Bilinmeyen komut: ${cmd}`);
commands[cmd]().catch((e) => fail(e.message));
