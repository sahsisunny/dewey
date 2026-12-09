import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import {
  FileOperationService,
  detectSensitivity,
  scanCleanUpCandidates,
  scanDirectory
} from './fileService.ts';

function withTempDir(fn: (dir: string) => void): void {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dewey-desktop-test-'));
  try {
    fn(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

test('dry-run produces exact plan without mutating files, apply moves, and undo restores byte-for-byte', () => {
  withTempDir((dir) => {
    const filePath = path.join(dir, 'gst_invoice_acme.txt');
    const content = 'Tax Invoice from Acme Corp INR 2,500';
    fs.writeFileSync(filePath, content, 'utf8');

    const logPath = path.join(dir, '.dewey-undo.json');
    const service = new FileOperationService(logPath);
    const proposals = scanDirectory(dir, {
      useTitleCase: true,
      dateAtStart: false,
      includeAmountInNames: true
    });

    assert.equal(proposals.length, 1);
    assert.equal(proposals[0].kind, 'invoice');
    assert.equal(proposals[0].destinationFolder, 'Invoices');

    const dry = service.applyProposals(dir, proposals, true);
    assert.equal(dry.length, 1);
    assert.equal(dry[0].applied, false);
    assert.equal(fs.existsSync(filePath), true);

    const applied = service.applyProposals(dir, proposals, false);
    assert.equal(applied.length, 1);
    assert.equal(applied[0].applied, true);
    assert.equal(applied[0].destinationPath, dry[0].destinationPath);
    assert.equal(fs.existsSync(filePath), false);
    assert.equal(fs.readFileSync(applied[0].destinationPath, 'utf8'), content);

    const undone = service.undoLastBatch();
    assert.equal(undone, 1);
    assert.equal(fs.existsSync(filePath), true);
    assert.equal(fs.readFileSync(filePath, 'utf8'), content);
  });
});

test('collisions append (2) and never overwrite existing files', () => {
  withTempDir((dir) => {
    const logPath = path.join(dir, '.dewey-undo.json');
    const service = new FileOperationService(logPath);
    const existingDir = path.join(dir, 'Invoices');
    fs.mkdirSync(existingDir, { recursive: true });
    fs.writeFileSync(path.join(existingDir, 'Invoice - Sample.txt'), 'EXISTING', 'utf8');

    const src = path.join(dir, 'sample.txt');
    fs.writeFileSync(src, 'Invoice NEW', 'utf8');

    const proposals = scanDirectory(dir, {
      useTitleCase: true,
      dateAtStart: false,
      includeAmountInNames: false
    });
    const res = service.applyProposals(dir, proposals, false);
    assert.equal(path.basename(res[0].destinationPath), 'Invoice - Sample (2).txt');
    assert.equal(fs.readFileSync(path.join(existingDir, 'Invoice - Sample.txt'), 'utf8'), 'EXISTING');
  });
});

test('skip rules ignore hidden files, partial downloads, and code projects', () => {
  withTempDir((dir) => {
    fs.writeFileSync(path.join(dir, '.hidden.txt'), 'secret');
    fs.writeFileSync(path.join(dir, 'movie.crdownload'), 'partial');
    fs.writeFileSync(path.join(dir, 'notes.txt'), 'study notes');

    const proposals = scanDirectory(dir, {
      useTitleCase: true,
      dateAtStart: false,
      includeAmountInNames: false
    });
    assert.equal(proposals.length, 1);
    assert.equal(proposals[0].originalName, 'notes.txt');

    // Now mark dir as a code project
    fs.writeFileSync(path.join(dir, 'package.json'), '{}');
    const codeProposals = scanDirectory(dir, {
      useTitleCase: true,
      dateAtStart: false,
      includeAmountInNames: false
    });
    assert.equal(codeProposals.length, 0);
  });
});

test('sensitive detector flags PAN/Aadhaar without leaking numbers in reason', () => {
  const res = detectSensitivity('tax.txt', 'My PAN is ABCDE1234F and Aadhaar 2345 6789 0123');
  assert.equal(res.isSensitive, true);
  assert.ok(res.reason);
  assert.equal(res.reason.includes('ABCDE1234F'), false);
  assert.equal(res.reason.includes('2345'), false);
});

test('clean up detects exact duplicate files without deleting', () => {
  withTempDir((dir) => {
    fs.writeFileSync(path.join(dir, 'a.txt'), 'identical content');
    fs.writeFileSync(path.join(dir, 'b.txt'), 'identical content');
    const items = scanCleanUpCandidates(dir);
    assert.equal(items.filter((i) => i.category === 'duplicates').length, 1);
  });
});

