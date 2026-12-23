/* Service worker: abre o painel mesmo sem internet. Estratégia "rede primeiro": com internet sempre busca a versão
   mais nova (e guarda uma cópia); sem internet usa a última cópia guardada. Dados do sistema (Supabase) nunca são guardados. */
var CACHE='sg-painel-v1';
self.addEventListener('install',function(e){self.skipWaiting();e.waitUntil(caches.open(CACHE).then(function(c){return c.addAll(['./','index.html','manifest.webmanifest','icon-192.png']).catch(function(){});}));});
self.addEventListener('activate',function(e){e.waitUntil(caches.keys().then(function(ks){return Promise.all(ks.filter(function(k){return k!==CACHE;}).map(function(k){return caches.delete(k);}));}).then(function(){return self.clients.claim();}));});
self.addEventListener('fetch',function(e){
  var r=e.request,u=new URL(r.url);
  if(r.method!=='GET'||u.hostname.indexOf('supabase')>=0)return;
  if(u.origin!==location.origin&&u.hostname!=='cdn.jsdelivr.net'&&u.hostname!=='fonts.gstatic.com'&&u.hostname!=='fonts.googleapis.com')return;
  e.respondWith(fetch(r).then(function(res){if(res&&(res.ok||res.type==='opaque')){var cp=res.clone();caches.open(CACHE).then(function(c){c.put(r,cp);});}return res;}).catch(function(){return caches.match(r).then(function(m){return m||(r.mode==='navigate'?caches.match('index.html'):Response.error());});}));
});
