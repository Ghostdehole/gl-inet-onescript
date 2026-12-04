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
    form.action = secure.href;
    form.method = 'post';
    form.acceptCharset = 'UTF-8';
    form.target = '_self';
    form.autocomplete = 'off';
    form.hidden = true;
    for (const [key, value] of [['luci_username', vm.form && vm.form.username || 'root'], ['luci_password', password]]) {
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
