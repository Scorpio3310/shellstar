import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ConfigError, defaultConfig, loadConfig } from "../../src/config.ts";

async function withFile(content: string, run: (path: string) => Promise<void>) {
  const dir = await mkdtemp(join(tmpdir(), "ledger-config-"));
  try {
    const path = join(dir, "ledger.config.json");
    await writeFile(path, content, "utf8");
    await run(path);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

test("without a file or variables, the defaults", async () => {
  assert.deepEqual(await loadConfig({ env: {} }), defaultConfig());
});

test("reads settings from the file", async () => {
  await withFile(
    JSON.stringify({
      data_file: "/var/lib/ledger/ledger.json",
      api_keys: ["k1", "k2"],
      port: 9090,
      default_locale: "en-GB",
      default_payment_terms_days: 14,
      company: { name: "Brightside Studio", address: ["12 Mill Lane"] },
      payments: { base_url: "https://pay.example/", secret: "s3cret" },
      rate_limit_per_minute: 120,
    }),
    async (path) => {
      const config = await loadConfig({ file: path, env: {} });
      assert.equal(config.dataFile, "/var/lib/ledger/ledger.json");
      assert.deepEqual(config.apiKeys, ["k1", "k2"]);
      assert.equal(config.port, 9090);
      assert.equal(config.defaultLocale, "en-GB");
      assert.equal(config.defaultPaymentTermsDays, 14);
      assert.equal(config.company.name, "Brightside Studio");
      assert.equal(config.company.email, "billing@ledger.example");
      assert.deepEqual(config.company.address, ["12 Mill Lane"]);
      assert.equal(config.payments.baseUrl, "https://pay.example");
      assert.equal(config.rateLimitPerMinute, 120);
    },
  );
});

test("variables win over the file", async () => {
  await withFile(JSON.stringify({ api_keys: ["from-file"], port: 9090 }), async (path) => {
    const config = await loadConfig({ env: { LEDGER_CONFIG: path, LEDGER_API_KEYS: "a, b,,c", LEDGER_PORT: "7070", LEDGER_PAYMENT_BASE_URL: "https://p.example//" } });
    assert.deepEqual(config.apiKeys, ["a", "b", "c"]);
    assert.equal(config.port, 7070);
    assert.equal(config.payments.baseUrl, "https://p.example");
  });
  assert.equal((await loadConfig({ env: { LEDGER_RATE_LIMIT: "0" } })).rateLimitPerMinute, 0);
  await assert.rejects(loadConfig({ env: { LEDGER_RATE_LIMIT: "lots" } }), /LEDGER_RATE_LIMIT/);
});

test("a mistake in the file is an error that names it", async () => {
  await withFile(JSON.stringify({ prot: 1 }), async (path) => {
    await assert.rejects(loadConfig({ file: path, env: {} }), (error: unknown) => error instanceof ConfigError && /unknown setting "prot"/.test(error.message));
  });
  await withFile(JSON.stringify({ port: 70000 }), async (path) => {
    await assert.rejects(loadConfig({ file: path, env: {} }), /port must be a port number/);
  });
  await withFile("{", async (path) => {
    await assert.rejects(loadConfig({ file: path, env: {} }), /is not JSON/);
  });
  await assert.rejects(loadConfig({ file: "/nonexistent/ledger.json", env: {} }), /Can't read the configuration/);
});
