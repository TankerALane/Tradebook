// One JSON line per event on stdout (TrueNAS shows container logs).

export function log(event: string, fields: Record<string, unknown> = {}): void {
    process.stdout.write(JSON.stringify({ t: new Date().toISOString(), event, ...fields }) + "\n");
}

export function errorText(err: unknown): string {
    return err instanceof Error ? err.message : String(err);
}
