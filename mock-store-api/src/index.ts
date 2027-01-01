import Fastify from 'fastify';

const app = Fastify({ logger: true });
let faultMode = false;

const restCatalog = [
  { sku_ean13: '8901725181222', item_title: 'Aashirvaad Atta 5 kg', sale_rate: 245, mrp_rate: 279, gst_slab: 5, qty_on_hand: 34 },
  { sku_ean13: '8901262010016', item_title: 'Amul Taaza Milk 1 L', sale_rate: 54, mrp_rate: 56, gst_slab: 0, qty_on_hand: 58 },
  { sku_ean13: '8904043901015', item_title: 'Tata Salt Iodized 1 kg', sale_rate: 28, mrp_rate: 30, gst_slab: 0, qty_on_hand: 81 }
];

app.get('/health', async () => ({ ok: true, faultMode }));

// Toggle fault mode to verify SkipQ circuit breakers & 5s timeouts!
app.post('/admin/fault', async (req) => {
  const body = (req.body || {}) as { enabled?: boolean };
  faultMode = Boolean(body.enabled);
  return { faultMode };
});

app.get('/v2/inventory', async (_req, reply) => {
  if (faultMode) {
    await new Promise((r) => setTimeout(r, 6000));
    return reply.code(503).send({ error: 'Upstream store ERP overloaded' });
  }
  return { items: restCatalog };
});

app.get('/v2/inventory/:barcode', async (req, reply) => {
  if (faultMode) return reply.code(503).send({ error: 'Store POS down' });
  const { barcode } = req.params as { barcode: string };
  const item = restCatalog.find((x) => x.sku_ean13 === barcode);
  if (!item) return reply.code(404).send({ error: 'Not found' });
  return item;
});

app.listen({ port: 4100, host: '0.0.0.0' }).then(() => {
  console.log('Mock Store API running at http://localhost:4100');
});
