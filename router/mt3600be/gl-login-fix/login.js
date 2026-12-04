function openLuciLogin(vm) {
    const target = nativeLuci('/cgi-bin/luci/');
    const passwordInput = vm.$el && vm.$el.querySelector('input[type="password"],input[autocomplete="current-password"]');
    const password = passwordInput ? passwordInput.value : (vm.form && vm.form.password);
    // A bare click keeps the native LuCI entry available to existing sessions.
    // A nonstandard GL web port may belong to a reverse proxy with separate services.
    if (!password || location.port || !['https:', 'http:'].includes(location.protocol)) {
        location.assign(target);
        return;
    }
    const form = document.createElement('form');
    const secure = new URL('/cgi-bin/luci/', location.origin);
    secure.protocol = 'https:';
    secure.port = '8443';
    const username = vm.form && vm.form.username || 'root';
    if (location.protocol === 'http:') {
        // A top-level HTTPS document is needed for LuCI's SameSite=Strict login.
        // The name, URL and browser storage carry no credentials.
        const bridge = new URL('/luci-static/resources/mt3600be-luci-login.html', secure);
        let popup = null;
        let timer;
        function cleanup() {
            clearTimeout(timer);
            window.removeEventListener('message', receive);
            window.removeEventListener('pagehide', cleanup);
        }
        function receive(event) {
            if (!popup || event.source !== popup || event.origin !== secure.origin || event.data !== 'mt3600be-luci-ready') return;
            cleanup();
            popup.postMessage({ kind: 'mt3600be-luci-submit', username, password }, secure.origin);
            if (passwordInput && passwordInput.value === password) passwordInput.value = '';
            if (vm.form && vm.form.password === password) vm.form.password = '';
        }
        window.addEventListener('message', receive);
        window.addEventListener('pagehide', cleanup, { once: true });
        timer = setTimeout(cleanup, 90000);
        popup = window.open(bridge.href, '_blank');
        if (!popup) {
            cleanup();
            location.assign(secure.href);
        }
        return;
    }
    form.action = secure.href;
    form.method = 'post';
    form.acceptCharset = 'UTF-8';
    form.target = '_self';
    form.autocomplete = 'off';
    form.hidden = true;
    for (const [key, value] of [['luci_username', username], ['luci_password', password]]) {
        const input = document.createElement('input');
        input.type = 'hidden';
        input.name = key;
        input.value = value;
        form.appendChild(input);
    }
    document.body.appendChild(form);
    try {
        form.submit();
    } finally {
        form.remove();
    }
}
