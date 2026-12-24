/* Service worker sem cache e sem modo offline: sempre busca a versão nova na internet.
   Ele existe só para o painel poder ser instalado como app; apaga qualquer cópia guardada por versões antigas. */
self.addEventListener('install',function(){self.skipWaiting();});
self.addEventListener('activate',function(e){e.waitUntil(caches.keys().then(function(ks){return Promise.all(ks.map(function(k){return caches.delete(k);}));}).then(function(){return self.clients.claim();}));});
self.addEventListener('fetch',function(){});
