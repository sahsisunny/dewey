import { contextBridge, ipcRenderer } from 'electron';
import type { CleanUpItem, DeweySettings, FileProposal, PreviewData, UndoRecord } from './core/types';

export interface DeweyAPI {
  pickFolder: () => Promise<string | null>;
  scanFolder: (folder: string, settings: DeweySettings) => Promise<FileProposal[]>;
  applyProposals: (
    folder: string,
    proposals: FileProposal[],
    dryRun: boolean
  ) => Promise<Array<{ sourcePath: string; destinationPath: string; applied: boolean }>>;
  undoLastBatch: () => Promise<number>;
  undoSingle: (recordId: string) => Promise<boolean>;
  getHistory: () => Promise<UndoRecord[]>;
  scanCleanUp: (folder: string) => Promise<CleanUpItem[]>;
  moveCleanUpItems: (folder: string, items: CleanUpItem[]) => Promise<number>;
  getPreview: (filePath: string) => Promise<PreviewData>;
  openFile: (filePath: string) => Promise<void>;
  revealFile: (filePath: string) => Promise<void>;
  openExternal: (url: string) => Promise<void>;
  loadSettings: () => Promise<DeweySettings>;
  saveSettings: (settings: DeweySettings) => Promise<void>;
  watchFolder: (folder: string | null) => Promise<void>;
  onFolderChanged: (cb: () => void) => () => void;
}

const api: DeweyAPI = {
  pickFolder: () => ipcRenderer.invoke('dewey:pickFolder'),
  scanFolder: (folder, settings) => ipcRenderer.invoke('dewey:scanFolder', folder, settings),
  applyProposals: (folder, proposals, dryRun) =>
    ipcRenderer.invoke('dewey:applyProposals', folder, proposals, dryRun),
  undoLastBatch: () => ipcRenderer.invoke('dewey:undoLastBatch'),
  undoSingle: (recordId) => ipcRenderer.invoke('dewey:undoSingle', recordId),
  getHistory: () => ipcRenderer.invoke('dewey:getHistory'),
  scanCleanUp: (folder) => ipcRenderer.invoke('dewey:scanCleanUp', folder),
  moveCleanUpItems: (folder, items) => ipcRenderer.invoke('dewey:moveCleanUpItems', folder, items),
  getPreview: (filePath) => ipcRenderer.invoke('dewey:getPreview', filePath),
  openFile: (filePath) => ipcRenderer.invoke('dewey:openFile', filePath),
  revealFile: (filePath) => ipcRenderer.invoke('dewey:revealFile', filePath),
  openExternal: (url) => ipcRenderer.invoke('dewey:openExternal', url),
  loadSettings: () => ipcRenderer.invoke('dewey:loadSettings'),
  saveSettings: (settings) => ipcRenderer.invoke('dewey:saveSettings', settings),
  watchFolder: (folder) => ipcRenderer.invoke('dewey:watchFolder', folder),
  onFolderChanged: (cb) => {
    const listener = () => cb();
    ipcRenderer.on('dewey:folderChanged', listener);
    return () => ipcRenderer.removeListener('dewey:folderChanged', listener);
  }
};

contextBridge.exposeInMainWorld('dewey', api);

