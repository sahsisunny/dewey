import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import type {
  CleanUpItem,
  DeweySettings,
  DocumentKind,
  FileProposal,
  UndoRecord
} from './types';

const SKIPPED_NAMES = new Set([
  '.git',
  '.svn',
  '.hg',
  'node_modules',
  'package.json',
  'package-lock.json',
  'pnpm-lock.yaml',
  'yarn.lock',
  'Cargo.toml',
  'Package.swift',
  'project.yml',
  'DerivedData',
  '.DS_Store',
  'Thumbs.db',
  'desktop.ini'
]);

const SKIPPED_EXTS = new Set([
  '.xcodeproj',
  '.xcworkspace',
  '.app',
  '.crdownload',
  '.part',
  '.tmp',
  '.download',
  '.icloud'
]);

const DESTINATION_BY_KIND: Record<DocumentKind, string> = {
  invoice: 'Invoices',
  receipt: 'Receipts',
  upi: 'UPI',
  contract: 'Contracts',
  resume: 'Resumes',
  study: 'Study',
  screenshot: 'Screenshots',
  recording: 'Recordings',
  archive: 'Archives',
  other: 'Other'
};

const SENSITIVE_PATTERNS: Array<{ label: string; regex: RegExp }> = [
  { label: 'PAN Card', regex: /\b[A-Z]{5}[0-9]{4}[A-Z]\b/ },
  { label: 'Aadhaar Number', regex: /\b[2-9][0-9]{3}\s?[0-9]{4}\s?[0-9]{4}\b/ },
  { label: 'SSN', regex: /\b\d{3}-\d{2}-\d{4}\b/ },
  { label: 'Payment Card', regex: /\b(?:\d[ -]*?){13,16}\b/ },
  {
    label: 'Sensitive Keyword',
    regex: /\b(passport|aadhaar|pan card|form 16|tax return|bank statement|ifsc|swift code|routing number)\b/i
  }
];

export function shouldSkipEntry(entryName: string, isSymlink: boolean, isDirectory: boolean): boolean {
  if (isSymlink) return true;
  if (entryName.startsWith('.')) return true;
  if (SKIPPED_NAMES.has(entryName)) return true;
  const ext = path.extname(entryName).toLowerCase();
  if (SKIPPED_EXTS.has(ext)) return true;
  // Skip code project directories or app bundles
  if (isDirectory) return true;
  return false;
}

export function isCodeProjectFolder(dirPath: string): boolean {
  const markers = ['.git', 'package.json', 'Cargo.toml', 'Package.swift', 'pyproject.toml'];
  return markers.some((m) => fs.existsSync(path.join(dirPath, m)));
}

export function detectSensitivity(fileName: string, textSample: string): { isSensitive: boolean; reason?: string } {
  const combined = `${fileName}\n${textSample}`;
  for (const p of SENSITIVE_PATTERNS) {
    if (p.regex.test(combined)) {
      // Never return the matched number itself — only the category label
      return { isSensitive: true, reason: `Matched ${p.label}` };
    }
  }
  return { isSensitive: false };
}

function readSafeTextSample(filePath: string, ext: string): string {
  const textExts = new Set(['.txt', '.md', '.csv', '.json', '.xml', '.html', '.log', '.ics']);
  if (!textExts.has(ext)) return '';
  try {
    const fd = fs.openSync(filePath, 'r');
    try {
      const buf = Buffer.alloc(8192);
      const bytesRead = fs.readSync(fd, buf, 0, buf.length, 0);
      return buf.subarray(0, bytesRead).toString('utf8');
    } finally {
      fs.closeSync(fd);
    }
  } catch {
    return '';
  }
}

function toTitleCase(input: string): string {
  return input
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .split(' ')
    .map((w) => (w.length > 0 ? w[0].toUpperCase() + w.slice(1) : w))
    .join(' ');
}

export function classifyAndSuggestName(
  filePath: string,
  stat: fs.Stats,
  settings: Pick<DeweySettings, 'useTitleCase' | 'dateAtStart' | 'includeAmountInNames'>
): Omit<FileProposal, 'id'> {
  const originalName = path.basename(filePath);
  const ext = path.extname(originalName).toLowerCase();
  const baseName = path.basename(originalName, path.extname(originalName));
  const textSample = readSafeTextSample(filePath, ext);
  const combined = `${baseName} ${textSample}`.toLowerCase();

  let kind: DocumentKind = 'other';
  let confidence = 62;
  let rationale = 'Fallback filename classification';

  if (/invoice|gst|bill|tax invoice/.test(combined)) {
    kind = 'invoice';
    confidence = 90;
    rationale = 'Matched invoice/billing keywords';
  } else if (/upi|gpay|phonepe|paytm|utr|bhim/.test(combined)) {
    kind = 'upi';
    confidence = 92;
    rationale = 'Matched UPI payment reference';
  } else if (/receipt|order|paid|payment/.test(combined)) {
    kind = 'receipt';
    confidence = 87;
    rationale = 'Matched receipt/payment keywords';
  } else if (/resume|cv|curriculum vitae/.test(combined)) {
    kind = 'resume';
    confidence = 91;
    rationale = 'Matched resume/CV keywords';
  } else if (/contract|agreement|nda|msa|offer letter/.test(combined)) {
    kind = 'contract';
    confidence = 88;
    rationale = 'Matched contract/agreement keywords';
  } else if (/notes|lecture|syllabus|exam|assignment|study|chapter/.test(combined)) {
    kind = 'study';
    confidence = 84;
    rationale = 'Matched study/academic keywords';
  } else if (/screenshot|screen shot|snip/.test(baseName.toLowerCase())) {
    kind = 'screenshot';
    confidence = 94;
    rationale = 'Matched screenshot filename';
  } else if (['.mp4', '.mov', '.mkv', '.webm', '.mp3', '.wav', '.m4a'].includes(ext)) {
    kind = 'recording';
    confidence = 86;
    rationale = 'Media/recording file extension';
  } else if (['.zip', '.tar', '.gz', '.7z', '.rar'].includes(ext)) {
    kind = 'archive';
    confidence = 90;
    rationale = 'Archive file extension';
  }

  const sensitivity = detectSensitivity(originalName, textSample);
  const dateStr = stat.mtime.toISOString().slice(0, 10);
  const cleaned = settings.useTitleCase ? toTitleCase(baseName) : baseName.trim();
  const kindLabel = kind === 'other' ? '' : `${toTitleCase(kind)} - `;

  let amountSuffix = '';
  if (settings.includeAmountInNames && textSample) {
    const amtMatch = textSample.match(/(?:INR|Rs\.?|USD|\$)\s?([0-9,]+(?:\.[0-9]{1,2})?)/i);
    if (amtMatch) {
      amountSuffix = ` - ${amtMatch[0].replace(/\s+/g, ' ').trim()}`;
    }
  }

  let stem = `${kindLabel}${cleaned}${amountSuffix}`.trim();
  if (settings.dateAtStart) {
    stem = `${dateStr} - ${stem}`;
  }
  // Sanitize characters unsafe on Windows/Linux/macOS
  stem = stem.replace(/[<>:"/\\|?*\x00-\x1F]/g, '-').slice(0, 140).trim();
  if (!stem) stem = baseName;

  const destinationFolder = sensitivity.isSensitive ? 'Private Vault' : DESTINATION_BY_KIND[kind];

  return {
    sourcePath: filePath,
    originalName,
    suggestedName: `${stem}${path.extname(originalName)}`,
    destinationFolder,
    kind,
    confidence: sensitivity.isSensitive ? Math.min(confidence, 75) : confidence,
    engine: 'RulesEngine',
    rationale: sensitivity.isSensitive
      ? `${rationale} · Flagged sensitive (${sensitivity.reason})`
      : rationale,
    isSensitive: sensitivity.isSensitive,
    sensitivityReason: sensitivity.reason,
    sizeBytes: stat.size,
    modifiedAt: stat.mtime.toISOString(),
    ext
  };
}

export class FileOperationService {
  private readonly logPath: string;
  private records: UndoRecord[] = [];

  constructor(logPath: string) {
    this.logPath = logPath;
    fs.mkdirSync(path.dirname(logPath), { recursive: true });
    this.load();
    this.reconcileUnfinishedIntents();
  }

  private load(): void {
    if (!fs.existsSync(this.logPath)) {
      this.records = [];
      return;
    }
    try {
      const raw = fs.readFileSync(this.logPath, 'utf8');
      this.records = JSON.parse(raw) as UndoRecord[];
    } catch {
      this.records = [];
    }
  }

  private persist(): void {
    const tmp = `${this.logPath}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(this.records, null, 2), 'utf8');
    fs.renameSync(tmp, this.logPath);
  }

  public reconcileUnfinishedIntents(): void {
    let changed = false;
    for (const rec of this.records) {
      if (rec.status === 'intent') {
        if (fs.existsSync(rec.destinationPath) && !fs.existsSync(rec.sourcePath)) {
          rec.status = 'completed';
          changed = true;
        }
      }
    }
    if (changed) this.persist();
  }

  public getHistory(): UndoRecord[] {
    return [...this.records].reverse();
  }

  public resolveCollision(targetPath: string): string {
    if (!fs.existsSync(targetPath)) return targetPath;
    const dir = path.dirname(targetPath);
    const ext = path.extname(targetPath);
    const stem = path.basename(targetPath, ext);
    let counter = 2;
    while (true) {
      const candidate = path.join(dir, `${stem} (${counter})${ext}`);
      if (!fs.existsSync(candidate)) return candidate;
      counter += 1;
    }
  }

  public applyProposals(
    rootDir: string,
    proposals: FileProposal[],
    dryRun: boolean
  ): Array<{ sourcePath: string; destinationPath: string; applied: boolean }> {
    const batchId = crypto.randomUUID();
    const results: Array<{ sourcePath: string; destinationPath: string; applied: boolean }> = [];

    for (const p of proposals) {
      if (!fs.existsSync(p.sourcePath)) continue;
      const destDir = path.join(rootDir, p.destinationFolder);
      const rawDest = path.join(destDir, p.suggestedName);
      if (path.resolve(p.sourcePath) === path.resolve(rawDest)) continue;
      const finalDest = this.resolveCollision(rawDest);

      if (dryRun) {
        results.push({ sourcePath: p.sourcePath, destinationPath: finalDest, applied: false });
        continue;
      }

      fs.mkdirSync(destDir, { recursive: true });
      const record: UndoRecord = {
        id: crypto.randomUUID(),
        batchId,
        sourcePath: p.sourcePath,
        destinationPath: finalDest,
        status: 'intent',
        timestamp: new Date().toISOString()
      };
      this.records.push(record);
      this.persist();

      fs.renameSync(p.sourcePath, finalDest);
      record.status = 'completed';
      this.persist();

      results.push({ sourcePath: p.sourcePath, destinationPath: finalDest, applied: true });
    }

    return results;
  }

  public undoLastBatch(): number {
    const lastCompleted = [...this.records].reverse().find((r) => r.status === 'completed');
    if (!lastCompleted) return 0;
    const batchRecords = this.records.filter(
      (r) => r.batchId === lastCompleted.batchId && r.status === 'completed'
    );
    let undoneCount = 0;

    for (const rec of [...batchRecords].reverse()) {
      if (!fs.existsSync(rec.destinationPath)) continue;
      fs.mkdirSync(path.dirname(rec.sourcePath), { recursive: true });
      const restorePath = this.resolveCollision(rec.sourcePath);
      fs.renameSync(rec.destinationPath, restorePath);
      rec.status = 'undone';
      undoneCount += 1;
    }
    this.persist();
    return undoneCount;
  }

  public undoSingle(recordId: string): boolean {
    const rec = this.records.find((r) => r.id === recordId && r.status === 'completed');
    if (!rec || !fs.existsSync(rec.destinationPath)) return false;
    fs.mkdirSync(path.dirname(rec.sourcePath), { recursive: true });
    const restorePath = this.resolveCollision(rec.sourcePath);
    fs.renameSync(rec.destinationPath, restorePath);
    rec.status = 'undone';
    this.persist();
    return true;
  }
}

export function scanDirectory(
  rootDir: string,
  settings: Pick<DeweySettings, 'useTitleCase' | 'dateAtStart' | 'includeAmountInNames'>
): FileProposal[] {
  if (!fs.existsSync(rootDir) || isCodeProjectFolder(rootDir)) {
    return [];
  }
  const entries = fs.readdirSync(rootDir, { withFileTypes: true });
  const proposals: FileProposal[] = [];

  for (const entry of entries) {
    if (shouldSkipEntry(entry.name, entry.isSymbolicLink(), entry.isDirectory())) {
      continue;
    }
    const fullPath = path.join(rootDir, entry.name);
    const stat = fs.statSync(fullPath);
    const suggestion = classifyAndSuggestName(fullPath, stat, settings);
    proposals.push({
      id: crypto.createHash('sha1').update(fullPath).digest('hex'),
      ...suggestion
    });
  }
  return proposals;
}

export function scanCleanUpCandidates(rootDir: string): CleanUpItem[] {
  if (!fs.existsSync(rootDir)) return [];
  const entries = fs.readdirSync(rootDir, { withFileTypes: true });
  const items: CleanUpItem[] = [];
  const hashGroups = new Map<string, Array<{ path: string; name: string; size: number }>>();
  const installerExts = new Set(['.dmg', '.exe', '.msi', '.deb', '.appimage', '.pkg']);
  const thirtyDaysMs = 30 * 24 * 60 * 60 * 1000;
  const now = Date.now();

  for (const entry of entries) {
    if (shouldSkipEntry(entry.name, entry.isSymbolicLink(), entry.isDirectory())) continue;
    const fullPath = path.join(rootDir, entry.name);
    const stat = fs.statSync(fullPath);
    const ext = path.extname(entry.name).toLowerCase();

    if (installerExts.has(ext)) {
      items.push({
        id: `inst-${fullPath}`,
        path: fullPath,
        name: entry.name,
        category: 'installers',
        sizeBytes: stat.size,
        reason: `Installer package (${ext})`
      });
    } else if (
      /screenshot|screen shot|snip/i.test(entry.name) &&
      now - stat.mtimeMs > thirtyDaysMs
    ) {
      items.push({
        id: `shot-${fullPath}`,
        path: fullPath,
        name: entry.name,
        category: 'oldScreenshots',
        sizeBytes: stat.size,
        reason: 'Screenshot older than 30 days'
      });
    }

    if (stat.size > 0 && stat.size < 50 * 1024 * 1024) {
      const hash = crypto.createHash('sha256').update(fs.readFileSync(fullPath)).digest('hex');
      const list = hashGroups.get(hash) ?? [];
      list.push({ path: fullPath, name: entry.name, size: stat.size });
      hashGroups.set(hash, list);
    }
  }

  for (const group of hashGroups.values()) {
    if (group.length > 1) {
      for (const dup of group.slice(1)) {
        items.push({
          id: `dup-${dup.path}`,
          path: dup.path,
          name: dup.name,
          category: 'duplicates',
          sizeBytes: dup.size,
          reason: `Exact duplicate of ${group[0].name}`
        });
      }
    }
  }

  return items;
}

