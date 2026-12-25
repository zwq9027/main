export function probeRuntime(): string;
export function runIlProbe(assemblyPath: string): string;
export function runWprProbe(assemblyPath: string): string;
export function runFna(surfaceId: string, width: number, height: number, assemblyPath: string): string;
export function getFnaStatus(): string;
export function runWpr(assemblyPath: string, surfaceId: string, width: number, height: number, dataDir: string, productId?: string): string;
export function requestWprExit(assemblyPath: string): string;
export function deleteGame(assemblyPath: string, dataDir: string, productId: string): string;
