const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../hosts-fix/hosts.js'), 'utf8');
const fields = new Map();
const section = {option(type, name) {
    assert.equal(type, form.Value);
    const field = {}; fields.set(name, field); return field;
}};
const form = {GridSection: Symbol(), Value: Symbol(), Map: class {
    constructor(config) { assert.equal(config, 'dhcp'); }
    section(type, name) { assert.equal(type, form.GridSection); assert.equal(name, 'domain'); return section; }
    render() { return fields; }
}};
const view = Function('view', 'form', '_', source)({extend: x => x}, form, x => x);
assert.equal(view.render(), fields);
assert.deepEqual([...fields.keys()], ['name','ip']);
assert.deepEqual(fields.get('name'), {datatype: 'hostname', rmempty: false});
assert.deepEqual(fields.get('ip'), {datatype: 'ipaddr("nomask")', rmempty: false});
assert.ok(section.addremove && section.anonymous && section.sortable);
console.log('Hostname view uses native DHCP domain records and IPv4/IPv6 validation.');
