// Farvater One iOS: wait for the build to be VALID -> export compliance -> What to Test -> RU cohort -> Beta App Review.
// node scripts/tf_submit_external.mjs <build> [--submit]. Without --submit it stops before the group. ASC_TOOLS: folder of asc.mjs.
import os from 'os';
const { call, get, A } = await import(`${process.env.ASC_TOOLS || os.homedir() + '/Desktop/проекты iOS/Farvater/appstore-2.0/tools/asc'}/asc.mjs`);
const NOTES = {
  ru: `Исправили срок подписки. После оплаты карточка на главном экране иногда показывала старую дату, теперь она обновляется сама.
Если сервер подписки не ответил, приложение так и пишет и не путает это с отсутствием интернета.
Перед чатом с поддержкой приложение спросит, можно ли отправить журнал соединений. По нему проще найти причину сбоя.
Проверьте, пожалуйста, верно ли показан срок и включается ли VPN как раньше. Если что-то не так, напишите в поддержку из приложения.`,
  'en-US': `Fixed the subscription term. After a payment the card on the home screen sometimes kept the old date. It now updates by itself.
If the subscription server does not answer, the app says so and no longer calls it a missing internet connection.
Before the support chat the app asks whether it may send the connection journal. It helps us find what went wrong.
Please check that the term is right and that the VPN turns on as before. If something is wrong, write to support from the app.`,
};
const ver = process.argv[2], submit = process.argv.includes('--submit');
if (!/^\d+$/.test(ver || '')) throw new Error('build number?');
const find = async () => (await get(`/v1/builds?filter[app]=${A}&filter[version]=${ver}&limit=1`)).data[0];
let b;
for (let i = 0; ; i++) {
  b = await find();
  const s = b?.attributes.processingState || 'NOT_FOUND';
  console.log(new Date().toISOString().slice(11, 19), ver, s);
  if (s === 'VALID') break;
  if (s === 'FAILED' || s === 'INVALID' || i > 60) process.exit(1);
  await new Promise(r => setTimeout(r, 20000));
}
if (b.attributes.usesNonExemptEncryption == null)
  await call('PATCH', `/v1/builds/${b.id}`, { data: { type: 'builds', id: b.id, attributes: { usesNonExemptEncryption: false } } });
const build = { build: { data: { type: 'builds', id: b.id } } };
const have = Object.fromEntries((await get(`/v1/builds/${b.id}/betaBuildLocalizations`)).data.map(x => [x.attributes.locale, x.id]));
for (const [locale, whatsNew] of Object.entries(NOTES)) {
  if (have[locale]) await call('PATCH', `/v1/betaBuildLocalizations/${have[locale]}`, { data: { type: 'betaBuildLocalizations', id: have[locale], attributes: { whatsNew } } });
  else await call('POST', '/v1/betaBuildLocalizations', { data: { type: 'betaBuildLocalizations', attributes: { locale, whatsNew }, relationships: build } });
  console.log('whatsNew', locale, 'ok');
}
if (submit) {
  const g = (await get(`/v1/apps/${A}/betaGroups?limit=50`)).data.find(x => !x.attributes.isInternalGroup && x.attributes.name === 'RU cohort');
  await call('POST', `/v1/betaGroups/${g.id}/relationships/builds`, { data: [{ type: 'builds', id: b.id }] });
  console.log('group', g.attributes.name, 'ok');
  const r = await call('POST', '/v1/betaAppReviewSubmissions', { data: { type: 'betaAppReviewSubmissions', relationships: build } });
  console.log('beta review', r.data.attributes);
}
console.log((await get(`/v1/builds/${b.id}/buildBetaDetail`)).data.attributes);
