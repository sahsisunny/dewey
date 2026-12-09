export type DocumentKind =
  | 'invoice'
  | 'receipt'
  | 'upi'
  | 'contract'
  | 'resume'
  | 'study'
  | 'screenshot'
  | 'recording'
  | 'archive'
  | 'other';

export interface FileProposal {
  id: string;
  sourcePath: string;
  originalName: string;
  suggestedName: string;
  destinationFolder: string;
  kind: DocumentKind;
  confidence: number; // 0..100
  engine: string;
  rationale: string;
  isSensitive: boolean;
  sensitivityReason?: string;
  sizeBytes: number;
  modifiedAt: string;
  ext: string;
}

export interface UndoRecord {
  id: string;
  batchId: string;
  sourcePath: string;
  destinationPath: string;
  status: 'intent' | 'completed' | 'undone';
  timestamp: string;
}

export interface CleanUpItem {
  id: string;
  path: string;
  name: string;
  category: 'duplicates' | 'installers' | 'oldScreenshots';
  sizeBytes: number;
  reason: string;
}

export interface DeweySettings {
  useTitleCase: boolean;
  dateAtStart: boolean;
  includeAmountInNames: boolean;
  autoSortMode: 'reviewFirst' | 'autoSortHighConfidence' | 'paused';
  quietHoursEnabled: boolean;
  quietHoursStart: string;
  quietHoursEnd: string;
  notificationsEnabled: boolean;
  sensitiveHandling: 'moveToPrivateVault' | 'askBeforeMoving' | 'neverTouch';
  managedFolders: string[];
}

export interface PreviewData {
  kind: 'image' | 'text' | 'pdf' | 'binary';
  dataUrl?: string;
  textSnippet?: string;
  sizeBytes: number;
}

