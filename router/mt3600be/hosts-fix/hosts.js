'use strict';
'require view';
'require form';
'require validation';

return view.extend({
    render() {
        const map = new form.Map('dhcp', _('Hostnames'));
        const records = map.section(form.GridSection, 'domain');
        records.anonymous = true;
        records.addremove = true;
        records.sortable = true;

        const name = records.option(form.Value, 'name', _('Hostname'));
        name.rmempty = false;
        name.validate = function(section, value) {
            const names = value.split(/[ \t]+/).filter(Boolean);
            return (names.length > 0 && names.every(host =>
                validation.types.hostname.call({value: host, assert: Boolean}))) ||
                _('Enter one or more hostnames separated by spaces.');
        };
        name.load = function(section) {
            const names = this.map.data.get('dhcp', section, 'name');
            return Array.isArray(names) ? names.join(' ') : names;
        };
        name.write = function(section, value) {
            const names = this.map.data.get('dhcp', section, 'name');
            return this.map.data.set('dhcp', section, 'name',
                Array.isArray(names) ? value.trim().split(/[ \t]+/) : value);
        };

        const address = records.option(form.Value, 'ip', _('IP address'));
        address.datatype = 'ipaddr("nomask")';
        address.rmempty = false;

        return map.render();
    }
});
