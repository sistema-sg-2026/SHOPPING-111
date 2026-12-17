/* Service worker mínimo: só habilita a instalação do painel (PWA). Não guarda nada em cache:
   toda requisição vai direto à rede, então o painel nunca fica preso em uma versão antiga. */
self.addEventListener('install',function(){self.skipWaiting();});
self.addEventListener('activate',function(e){e.waitUntil(self.clients.claim());});
self.addEventListener('fetch',function(e){e.respondWith(fetch(e.request));});
