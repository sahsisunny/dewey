import { app, BrowserWindow, dialog, ipcMain, shell } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { FileOperationService, scanCleanUpCandidates, scanDirectory } from './core/fileService';
import type { CleanUpItem, DeweySettings, FileProposal, PreviewData } from './core/types';

let mainWindow: BrowserWindow | null = null;
let watcher: fs.FSWatcher | null = null;
let watchDebounce: NodeJS.Timeout | null = null;

function getDataDir(): string {
  return path.join(app.getPath('userData'), 'dewey-data');
}

function getSettingsPath(): string {
  return path.join(getDataDir(), 'settings.json');
}

function defaultSettings(): DeweySettings {
  return {
    useTitleCase: true,
    dateAtStart: false,
    includeAmountInNames: true,
    autoSortMode: 'reviewFirst',
    quietHoursEnabled: false,
    quietHoursStart: '22:00',
    quietHoursEnd: '07:00',
    notificationsEnabled: true,
    sensitiveHandling: 'moveToPrivateVault',
    managedFolders: []
  };
}

function loadSettingsFromDisk(): DeweySettings {
  const settingsPath = getSettingsPath();
  if (!fs.existsSync(settingsPath)) return defaultSettings();
  try {
    return { ...defaultSettings(), ...JSON.parse(fs.readFileSync(settingsPath, 'utf8')) };
  } catch {
    return defaultSettings();
  }
}

function saveSettingsToDisk(settings: DeweySettings): void {
  const dir = getDataDir();
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(getSettingsPath(), JSON.stringify(settings, null, 2), 'utf8');
}

function createWindow(): void {
  mainWindow = new BrowserWindow({
    width: 1280,
    height: 820,
    minWidth: 980,
    minHeight: 660,
    backgroundColor: '#171C19',
    titleBarStyle: process.platform === 'darwin' ? 'hiddenInset' : 'default',
    icon: path.join(__dirname, '..', 'build', 'icon.png'),
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false
    }
  });

  if (process.env.VITE_DEV_SERVER_URL) {
    mainWindow.loadURL(process.env.VITE_DEV_SERVER_URL);
  } else {
    mainWindow.loadFile(path.join(__dirname, '..', 'dist', 'index.html'));
  }
}

app.whenReady().then(() => {
  const fileService = new FileOperationService(path.join(getDataDir(), 'undo-log.json'));

  ipcMain.handle('dewey:pickFolder', async () => {
    const res = await dialog.showOpenDialog({
      properties: ['openDirectory', 'createDirectory']
    });
    if (res.canceled || res.filePaths.length === 0) return null;
    return res.filePaths[0];
  });

  ipcMain.handle('dewey:scanFolder', async (_e, folder: string, settings: DeweySettings) => {
    return scanDirectory(folder, settings);
  });

  ipcMain.handle(
    'dewey:applyProposals',
    async (_e, folder: string, proposals: FileProposal[], dryRun: boolean) => {
      return fileService.applyProposals(folder, proposals, dryRun);
    }
  );

  ipcMain.handle('dewey:undoLastBatch', async () => fileService.undoLastBatch());
  ipcMain.handle('dewey:undoSingle', async (_e, recordId: string) => fileService.undoSingle(recordId));
  ipcMain.handle('dewey:getHistory', async () => fileService.getHistory());
  ipcMain.handle('dewey:scanCleanUp', async (_e, folder: string) => scanCleanUpCandidates(folder));

  ipcMain.handle('dewey:moveCleanUpItems', async (_e, folder: string, items: CleanUpItem[]) => {
    const proposals: FileProposal[] = items.map((item) => ({
      id: item.id,
      sourcePath: item.path,
      originalName: item.name,
      suggestedName: item.name,
      destinationFolder: 'Clean Up',
      kind: 'other',
      confidence: 100,
      engine: 'CleanUp',
      rationale: item.reason,
      isSensitive: false,
      sizeBytes: item.sizeBytes,
      modifiedAt: new Date().toISOString(),
      ext: path.extname(item.name).toLowerCase()
    }));
    const res = fileService.applyProposals(folder, proposals, false);
    return res.filter((r) => r.applied).length;
  });

  ipcMain.handle('dewey:getPreview', async (_e, filePath: string): Promise<PreviewData> => {
    if (!fs.existsSync(filePath)) {
      return { kind: 'binary', sizeBytes: 0 };
    }
    const stat = fs.statSync(filePath);
    const ext = path.extname(filePath).toLowerCase();
    const imageExts = new Set(['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp']);
    const textExts = new Set(['.txt', '.md', '.csv', '.json', '.xml', '.html', '.log', '.ics']);

    if (imageExts.has(ext) && stat.size < 15 * 1024 * 1024) {
      const mime = ext === '.jpg' ? 'image/jpeg' : `image/${ext.slice(1)}`;
      const b64 = fs.readFileSync(filePath).toString('base64');
      return { kind: 'image', dataUrl: `data:${mime};base64,${b64}`, sizeBytes: stat.size };
    }
    if (textExts.has(ext)) {
      const textSnippet = fs.readFileSync(filePath, 'utf8').slice(0, 4000);
      return { kind: 'text', textSnippet, sizeBytes: stat.size };
    }
    if (ext === '.pdf') {
      return { kind: 'pdf', sizeBytes: stat.size };
    }
    return { kind: 'binary', sizeBytes: stat.size };
  });

  ipcMain.handle('dewey:openFile', async (_e, filePath: string) => {
    await shell.openPath(filePath);
  });

  ipcMain.handle('dewey:revealFile', async (_e, filePath: string) => {
    shell.showItemInFolder(filePath);
  });

  ipcMain.handle('dewey:openExternal', async (_e, url: string) => {
    await shell.openExternal(url);
  });

  ipcMain.handle('dewey:loadSettings', async () => loadSettingsFromDisk());
  ipcMain.handle('dewey:saveSettings', async (_e, settings: DeweySettings) => {
    saveSettingsToDisk(settings);
  });

  ipcMain.handle('dewey:watchFolder', async (_e, folder: string | null) => {
    if (watcher) {
      watcher.close();
      watcher = null;
    }
    if (!folder || !fs.existsSync(folder)) return;
    watcher = fs.watch(folder, { persistent: false }, () => {
      if (watchDebounce) clearTimeout(watchDebounce);
      watchDebounce = setTimeout(() => {
        mainWindow?.webContents.send('dewey:folderChanged');
      }, 600);
    });
  });

  createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (watcher) watcher.close();
  if (process.platform !== 'darwin') app.quit();
});

