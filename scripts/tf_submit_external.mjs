// Farvater One iOS: wait for the build to be VALID -> export compliance -> What to Test -> RU cohort -> Beta App Review.
// node scripts/tf_submit_external.mjs <build> [--submit]. Without --submit it stops before the group. ASC_TOOLS: folder of asc.mjs.
import os from 'os';
const { call, get, A } = await import(`${process.env.ASC_TOOLS || os.homedir() + '/Desktop/проекты iOS/Farvater/appstore-2.0/tools/asc'}/asc.mjs`);
const NOTES = {
  ru: `Исправили обрыв связи там, где мобильный интернет переходит на белые списки. Раньше загрузка в этот момент обрывалась и начиналась сначала, теперь должна продолжиться с того же места.
Если соединение молча перестало отвечать, приложение само перейдёт на другое.
Проверьте, пожалуйста, включается ли VPN как раньше. Если бываете в местах с белыми списками, начните там загрузку или видео и посмотрите, не прервётся ли. О сбоях пишите в поддержку из приложения.`,
  'en-US': `Fixed a dropped connection in places where mobile internet switches to an allowlist. A download used to break off at that moment and start over. It should now continue from the same point.
If a connection silently stops responding, the app moves to another one by itself.
Please check that the VPN turns on as before. If you visit places with an allowlist, start a download or a video there and see whether it gets interrupted. Report any trouble to support from the app.`,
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
