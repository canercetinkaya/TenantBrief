import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import { test } from 'node:test';

const template = readFileSync(new URL('../../assets/report-template.html', import.meta.url), 'utf8');
function block(start, end) {
  const first = template.indexOf(`    function ${start}(`);
  const last = template.indexOf(`    function ${end}(`, first + 1);
  assert.ok(first >= 0 && last > first);
  return template.slice(first, last);
}

function loadReportUi(isTr) {
  const evidence = [
    { Source: 'Maester', Id: 'MT.1009', EngineVersion: '3.0.0', Status: 'Passed', Result: 'First engine evidence' },
    { Source: 'ScubaGear', Id: 'SCUBA-MS.AAD.1.1v1', Title: 'Source title', Status: 'Failed',
      Scope: 'Microsoft 365', Result: 'Second evidence with "quotes"\nand <img src=x onerror="alert(1)">',
      Description: 'A source description', SkippedReason: 'A source reason', EvidenceTruncated: true },
  ];
  const sample = { Id: '=synthetic()', Status: 'Failed', StatusConflict: true, SourceObservations: evidence,
    CanonicalId: 'TB-ID-LEGACY-AUTH', ControlFamilyId: 'Identity', Remediation: 'Verified draft guidance',
    Title: 'Typed finding', Sources: ['Maester', 'ScubaGear'] };
  const state = { evidence, sample, csv: null, findings: {}, counter: {}, query: '' };
  const context = vm.createContext({
    isTr, statusLabel: s => s, riskLabel: s => s, costLabel: s => s, DATA: { Language: isTr ? 'tr' : 'en' },
    F: [sample], activeSourceFilter: 'ALL', activeStatusFilter: 'ALL', activePillarFilter: 'ALL', activeRiskFilter: 'ALL',
    currentFiltered: [], document: {
      getElementById: id => id === 'findingsList' ? state.findings : id === 'showingCount' ? state.counter :
        id === 'searchInput' ? { value: state.query } : { value: 'ALL' },
      createElement: () => ({ click() {} }),
    },
    Blob, URL: { createObjectURL: blob => { state.csv = blob; return 'blob:test'; } },
  });
  vm.runInContext(block('esc', 'getDomains') + block('getDomains', 'switchView') + block('getSourceObservations', 'renderSprint7Visuals'), context);
  return { state, context };
}

// Standard read of quoted CSV fields, preserving multiline evidence and doubled quotes.
function parseCsv(csv) {
  const records = [];
  let row = [], value = '', inString = false;
  for (let i = 0; i < csv.length; i++) {
    const c = csv[i];
    if (c === '"') {
      if (inString && csv[i+1] === '"') { value += '"'; i++; }
      else inString = !inString;
    } else if (c === ',' && !inString) {
      row.push(value); value = '';
    } else if (c === '\n' && !inString) {
      row.push(value); records.push(row); row = []; value = '';
    } else value += c;
  }
  row.push(value); records.push(row);
  return records;
}

test('correlated HTML and CSV keep distinct source evidence and escape untrusted labels', async () => {
  for (const isTr of [true, false]) {
    const { state, context } = loadReportUi(isTr);
    vm.runInContext('renderFindings(); exportCsv();', context);
    const html = state.findings.innerHTML;
    assert.match(html, /First engine evidence/);
    assert.match(html, /Second evidence with &quot;quotes&quot;/);
    assert.match(html, /&lt;img/);
    assert.doesNotMatch(html, /<img/);
    assert.match(html, /SCUBA-MS\.AAD\.1\.1v1/);
    assert.match(html, /Maester<\/strong> · 3\.0\.0/);
    assert.match(html, /Verified draft guidance/);
    assert.match(html, isTr ? /Kaynak sonuçları uyuşmuyor/ : /Source results disagree/);
    assert.match(html, isTr ? /Tam metin JSON raporunda/ : /See the JSON report for full text/);
    const [headers, record] = parseCsv(await state.csv.text());
    assert.equal(record[headers.indexOf('Id')], "'=synthetic()");
    assert.equal(record[headers.indexOf('StatusConflict')], 'true');
    assert.equal(record[headers.indexOf('ControlFamilyId')], 'Identity');
    assert.deepEqual(JSON.parse(record[headers.indexOf('SourceObservations')]), state.evidence);
    state.query = 'no matching control';
    vm.runInContext('renderFindings(); exportCsv();', context);
    assert.equal(parseCsv(await state.csv.text()).length, 1, 'an empty filtered selection must not export all findings');
  }
});


test('source coverage cards and simulator can distinguish a source pass from the aggregate failure', () => {
  const { context } = loadReportUi(false);
  const sample = vm.runInContext(`JSON.stringify({
    maester: getSourceEvidenceRows(F, "Maester").map(o => o.Status),
    scuba: getSourceEvidenceRows(F, "ScubaGear").map(o => o.Status),
    legacy: getSourceEvidenceRows([{ Sources: ["A", "B"], SourceStatuses: { A: "Passed", B: "Failed" }, Status: "Failed", Risk: "High" }], "A"),
    legacyUnknown: getSourceEvidenceRows([{ Sources: ["A", "B"], Status: "Failed", Risk: "High" }], "A"),
  })`, context);
  assert.deepEqual(JSON.parse(sample), {
    maester: ['Passed'], scuba: ['Failed'],
    legacy: [{ Status: 'Passed', Risk: '' }],
    legacyUnknown: [{ Status: '', Risk: '' }],
  });
});
