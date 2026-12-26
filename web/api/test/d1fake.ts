import { createRequire } from 'node:module';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// O vite não conhece node:sqlite; carrega pelo require.
const { DatabaseSync } = createRequire(import.meta.url)('node:sqlite') as typeof import('node:sqlite');

// D1 de mentira sobre SQLite em memória, rodando as migrações de verdade.
export function novoBanco(): D1Database {
  const db = new DatabaseSync(':memory:');
  db.exec('PRAGMA foreign_keys = ON');
  const dir = join(dirname(fileURLToPath(import.meta.url)), '..', 'migrations');
  for (const f of readdirSync(dir).sort()) db.exec(readFileSync(join(dir, f), 'utf8'));
  const stmt = (sql: string, args: unknown[] = []) => {
    const s = db.prepare(sql);
    return {
      bind: (...a: unknown[]) => stmt(sql, a),
      first: async () => (s.get(...(args as never[])) as unknown) ?? null,
      all: async () => ({ results: s.all(...(args as never[])) }),
      run: async () => {
        const r = s.run(...(args as never[]));
        return { success: true, meta: { changes: Number(r.changes) } };
      },
    };
  };
  return { prepare: (sql: string) => stmt(sql) } as unknown as D1Database;
}
