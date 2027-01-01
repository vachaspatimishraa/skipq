import { config } from '../config.js';
import { hashPassword, encryptSecret, type Role } from '../crypto.js';
import { logger } from '../logger.js';
import type { FieldMapping, NormalizedProduct } from '../adapters/inventory-adapter.js';
import { pgStore, type PersistedStatePayload } from './postgres-store.js';

export interface StoreRecord {
  id: string;
  code: string;
  name: string;
  branch: string;
  category: string;
  lat: number;
  lng: number;
  adapterMode: 'REST_V2' | 'GRAPHQL' | 'CSV_FALLBACK';
  apiEndpoint?: string;
  apiKeyEncrypted?: string;
  fieldMapping: FieldMapping;
  isActive: boolean;
  commissionPct: number;
  createdAt: string;
}

export interface GuardRecord {
  id: string;
  storeId: string;
  localId: string; // unique ONLY within storeId!
  displayId: string; // e.g., DM-G01, VM-G01
  fullName: string;
  assignedGate: string;
  shift: string;
  passwordHash: string; // Argon2id
  mustResetPassword: boolean;
  isActive: boolean;
  checksToday: number;
}

export interface UserRecord {
  id: string;
  email: string;
  phone: string;
  name: string;
  role: Role;
  passwordHash: string; // Argon2id
  isBanned: boolean;
  createdAt: string;
}

export interface OrderItemRecord {
  barcode: string;
  name: string;
  qty: number;
  price: number;
  gstPct: number;
}

export interface OrderRecord {
  id: string;
  billNumber: string;
  storeId: string;
  storeName: string;
  userId: string;
  userName: string;
  status: 'PAID' | 'EXIT_APPROVED' | 'FLAGGED' | 'REFUNDED';
  items: OrderItemRecord[];
  totalAmount: number;
  gstAmount: number;
  savingsAmount: number;
  upiApp: string;
  upiRef: string;
  exitApprovedAt: string | null;
  exitGuardId: string | null;
  idempotencyKey: string;
  createdAt: string;
}

export interface TrustFlagRecord {
  id: string;
  userId: string;
  userName: string;
  storeId: string;
  storeName: string;
  orderId: string;
  billNumber: string;
  guardDisplayId: string;
  reason: string;
  note: string;
  appealText: string | null;
  status: 'ACTIVE' | 'APPEALED' | 'CLEARED' | 'UPHELD';
  createdAt: string;
}

export interface AdCampaignRecord {
  id: string;
  title: string;
  subtitle: string;
  imageUrl?: string;
  ctaLabel: string;
  targetUrl: string;
  targetCategory?: string;
  isActive: boolean;
  impressions: number;
  clicks: number;
  cpmRate: number;
  createdAt: string;
}

export interface AppReleaseRecord {
  id: string;
  platform: 'android' | 'ios';
  latestVer: string;
  minVer: string;
  updateMode: 'OPTIONAL' | 'FORCE';
  releaseNotes: string;
  playStoreUrl: string;
  apkDirectUrl: string;
  isActive: boolean;
  publishedAt: string;
}

export interface SyncLogRecord {
  id: string;
  storeId: string;
  storeName: string;
  event: string;
  detail: string;
  status: string;
  latencyMs: number;
  createdAt: string;
}

export interface IdempotencyEntry {
  statusCode: number;
  body: unknown;
}

export interface NotificationRecord {
  id: string;
  userId: string | 'ALL';
  title: string;
  message: string;
  sentAt: string;
}

export interface AdNetworkConfigRecord {
  provider: 'ADMOB' | 'SPONSORED' | 'HYBRID';
  admobBannerUnitId: string;
  admobInterstitialUnitId: string;
  isEnabled: boolean;
  estimatedMonthlyCpmInr: number;
}

export class SkipQRepository {
  stores = new Map<string, StoreRecord>();
  guards = new Map<string, GuardRecord>();
  users = new Map<string, UserRecord>();
  products = new Map<string, NormalizedProduct[]>(); // storeId -> products
  orders = new Map<string, OrderRecord>(); // orderId -> order
  flags = new Map<string, TrustFlagRecord>();
  ads = new Map<string, AdCampaignRecord>();
  releases = new Map<string, AppReleaseRecord>();
  notifications: NotificationRecord[] = [];
  adNetworkConfig: AdNetworkConfigRecord = {
    provider: 'HYBRID',
    admobBannerUnitId: 'ca-app-pub-3940256099942544/6300978111',
    admobInterstitialUnitId: 'ca-app-pub-3940256099942544/1033173712',
    isEnabled: true,
    estimatedMonthlyCpmInr: 180
  };
  syncLogs: SyncLogRecord[] = [];
  idempotency = new Map<string, IdempotencyEntry>();
  private orderSeq = 1043;
  private flagSeq = 2;
  private seeded = false;

  serialize(): PersistedStatePayload {
    const productsObj: Record<string, unknown[]> = {};
    for (const [k, v] of this.products.entries()) productsObj[k] = v;
    return {
      stores: [...this.stores.values()],
      guards: [...this.guards.values()],
      users: [...this.users.values()],
      products: productsObj,
      orders: [...this.orders.values()],
      flags: [...this.flags.values()],
      ads: [...this.ads.values()],
      releases: [...this.releases.values()],
      syncLogs: this.syncLogs,
      notifications: this.notifications,
      adNetworkConfig: this.adNetworkConfig,
      idempotency: [...this.idempotency.entries()].slice(-500),
      orderSeq: this.orderSeq,
      flagSeq: this.flagSeq
    };
  }

  hydrate(p: PersistedStatePayload): void {
    this.stores = new Map((p.stores as StoreRecord[]).map((s) => [s.id, s]));
    this.guards = new Map((p.guards as GuardRecord[]).map((g) => [g.id, g]));
    this.users = new Map((p.users as UserRecord[]).map((u) => [u.id, u]));
    this.products = new Map(Object.entries(p.products || {}) as Array<[string, NormalizedProduct[]]>);
    this.orders = new Map((p.orders as OrderRecord[]).map((o) => [o.id, o]));
    this.flags = new Map((p.flags as TrustFlagRecord[]).map((f) => [f.id, f]));
    this.ads = new Map((p.ads as AdCampaignRecord[]).map((a) => [a.id, a]));
    this.releases = new Map((p.releases as AppReleaseRecord[]).map((r) => [r.id, r]));
    this.syncLogs = (p.syncLogs as SyncLogRecord[]) || [];
    this.notifications = (p.notifications as NotificationRecord[]) || [];
    if (p.adNetworkConfig) this.adNetworkConfig = p.adNetworkConfig as AdNetworkConfigRecord;
    this.idempotency = new Map((p.idempotency || []) as Array<[string, IdempotencyEntry]>);
    this.orderSeq = p.orderSeq || 1043;
    this.flagSeq = p.flagSeq || 2;
  }

  persist(): void {
    if (pgStore.isEnabled) {
      pgStore.scheduleSave(this.serialize());
    }
  }

  private async ensureSuperAdminFromEnv(): Promise<void> {
    if (!config.SUPER_ADMIN_EMAIL || !config.SUPER_ADMIN_PASSWORD) return;
    const emailLower = config.SUPER_ADMIN_EMAIL.toLowerCase();
    const superHash = await hashPassword(config.SUPER_ADMIN_PASSWORD);
    const existingByEmail = [...this.users.values()].find((u) => u.email.toLowerCase() === emailLower);
    if (existingByEmail) {
      existingByEmail.role = 'SUPER_ADMIN';
      existingByEmail.passwordHash = superHash;
      existingByEmail.isBanned = false;
    } else {
      this.users.set('usr-super-env', {
        id: 'usr-super-env',
        email: emailLower,
        phone: '+91 0000000000',
        name: 'SkipQ Founder',
        role: 'SUPER_ADMIN',
        passwordHash: superHash,
        isBanned: false,
        createdAt: new Date().toISOString()
      });
    }
    this.persist();
    logger.info({ email: emailLower }, 'Synced SUPER_ADMIN account from environment variables');
  }

  async seed(): Promise<void> {
    if (this.seeded) return;
    this.seeded = true;

    // Connect to Neon PostgreSQL when DATABASE_URL is configured
    if (config.DATABASE_URL) {
      await pgStore.connect();
      const existing = await pgStore.load();
      if (existing && (existing.users?.length > 0 || existing.stores?.length > 0)) {
        this.hydrate(existing);
        await this.ensureSuperAdminFromEnv();
        logger.info(
          { stores: this.stores.size, users: this.users.size, orders: this.orders.size },
          'Hydrated SkipQ state from PostgreSQL'
        );
        return;
      }
    }

    // In production without SEED_DEMO_DATA, never auto-create weak demo passwords!
    if (config.NODE_ENV === 'production' && !config.SEED_DEMO_DATA) {
      if (config.SUPER_ADMIN_EMAIL && config.SUPER_ADMIN_PASSWORD) {
        await this.ensureSuperAdminFromEnv();
      } else {
        logger.warn('Production started with no SUPER_ADMIN_EMAIL/PASSWORD and SEED_DEMO_DATA=false');
      }
      this.persist();
      return;
    }

    const dmAdminPw = await hashPassword('admin123');
    const superPw = await hashPassword('super123');
    const customerPw = await hashPassword('user123');
    const dmG01Pw = await hashPassword('dm123');
    const dmG02Pw = await hashPassword('temp123');
    const vmG01Pw = await hashPassword('vm123');

    const defaultMap: FieldMapping = {
      barcode: 'sku_ean13',
      name: 'item_title',
      price: 'sale_rate',
      mrp: 'mrp_rate',
      gstPct: 'gst_slab',
      stock: 'qty_on_hand'
    };

    const s1: StoreRecord = {
      id: 'store-dm',
      code: 'DM',
      name: 'Downtown Metro Store',
      branch: 'Sector 18 Mall',
      category: 'Grocery',
      lat: 28.5706,
      lng: 77.3219,
      adapterMode: 'REST_V2',
      apiEndpoint: 'http://localhost:4100/v2/inventory',
      apiKeyEncrypted: encryptSecret('dm-secret-key'),
      fieldMapping: defaultMap,
      isActive: true,
      commissionPct: 1.5,
      createdAt: new Date().toISOString()
    };
    const s2: StoreRecord = {
      id: 'store-vm',
      code: 'VM',
      name: 'Vishal Mega Mart',
      branch: 'Central Plaza',
      category: 'Fashion',
      lat: 28.5762,
      lng: 77.3315,
      adapterMode: 'GRAPHQL',
      apiEndpoint: 'https://pos.vishalmegamart.in/graphql',
      apiKeyEncrypted: encryptSecret('vm-secret-key'),
      fieldMapping: {
        barcode: 'gtin',
        name: 'productName',
        price: 'netPrice',
        mrp: 'listPrice',
        gstPct: 'taxPercent',
        stock: 'availableUnits'
      },
      isActive: true,
      commissionPct: 1.5,
      createdAt: new Date().toISOString()
    };
    this.stores.set(s1.id, s1);
    this.stores.set(s2.id, s2);

    // Same local ID "G01" inside two different malls -> ZERO collision!
    this.guards.set('grd-dm-g01', {
      id: 'grd-dm-g01', storeId: s1.id, localId: 'G01', displayId: 'DM-G01',
      fullName: 'Ramesh Kumar', assignedGate: 'Exit Gate 2', shift: 'Morning',
      passwordHash: dmG01Pw, mustResetPassword: false, isActive: true, checksToday: 48
    });
    this.guards.set('grd-dm-g02', {
      id: 'grd-dm-g02', storeId: s1.id, localId: 'G02', displayId: 'DM-G02',
      fullName: 'Suresh Yadav', assignedGate: 'Main Exit 1', shift: 'Evening',
      passwordHash: dmG02Pw, mustResetPassword: true, isActive: true, checksToday: 12
    });
    this.guards.set('grd-vm-g01', {
      id: 'grd-vm-g01', storeId: s2.id, localId: 'G01', displayId: 'VM-G01',
      fullName: 'Vikram Singh', assignedGate: 'Exit Gate 1', shift: 'Full Day',
      passwordHash: vmG01Pw, mustResetPassword: false, isActive: true, checksToday: 62
    });

    this.users.set('usr-rahul', {
      id: 'usr-rahul', email: 'rahul@skipq.in', phone: '+91 98••••4120',
      name: 'Rahul Verma', role: 'CUSTOMER', passwordHash: customerPw, isBanned: false,
      createdAt: new Date().toISOString()
    });
    this.users.set('usr-mall-dm', {
      id: 'usr-mall-dm', email: 'admin@dm.skipq.in', phone: '+91 98••••1111',
      name: 'DM Mall Admin', role: 'MALL_ADMIN', passwordHash: dmAdminPw, isBanned: false,
      createdAt: new Date().toISOString()
    });
    this.users.set('usr-super', {
      id: 'usr-super', email: 'founder@skipq.in', phone: '+91 98••••0001',
      name: 'SkipQ Founder', role: 'SUPER_ADMIN', passwordHash: superPw, isBanned: false,
      createdAt: new Date().toISOString()
    });

    this.products.set(s1.id, [
      { barcode: '8901725181222', name: 'Aashirvaad Atta 5 kg', category: 'Staples', price: 245, mrp: 279, gstPct: 5, stock: 34 },
      { barcode: '8901262010016', name: 'Amul Taaza Milk 1 L', category: 'Dairy', price: 54, mrp: 56, gstPct: 0, stock: 58 },
      { barcode: '8904043901015', name: 'Tata Salt Iodized 1 kg', category: 'Staples', price: 28, mrp: 30, gstPct: 0, stock: 81 },
      { barcode: '8901058851298', name: 'Maggi Noodles 4-Pack', category: 'Snacks', price: 56, mrp: 60, gstPct: 12, stock: 42 },
      { barcode: '2104500008507', name: 'Shimla Apples (0.85 kg)', category: 'Produce', price: 153, mrp: 170, gstPct: 0, stock: 16, isWeighted: true }
    ]);
    this.products.set(s2.id, [
      { barcode: '4009912883012', name: 'Men Cotton Kurta (L)', category: 'Fashion', price: 599, mrp: 899, gstPct: 12, stock: 14 },
      { barcode: '8901030704680', name: 'Surf Excel Matic 1 kg', category: 'Home Care', price: 229, mrp: 260, gstPct: 18, stock: 27 },
      { barcode: '8901537012011', name: 'India Gate Basmati 5 kg', category: 'Staples', price: 485, mrp: 540, gstPct: 5, stock: 19 }
    ]);

    this.orders.set('ord-1041', {
      id: 'ord-1041', billNumber: 'SQ-2026-1041', storeId: s1.id, storeName: s1.name,
      userId: 'usr-rahul', userName: 'Rahul Verma', status: 'PAID',
      items: [{ barcode: '8904043901015', name: 'Tata Salt Iodized 1 kg', qty: 1, price: 28, gstPct: 0 }],
      totalAmount: 28, gstAmount: 0, savingsAmount: 2, upiApp: 'GPay', upiRef: 'UPI435910000001',
      exitApprovedAt: null, exitGuardId: null, idempotencyKey: 'seed-1041',
      createdAt: new Date().toISOString()
    });

    this.ads.set('ad-1', {
      id: 'ad-1',
      title: 'Weekend Grocery Fest — Flat ₹100 Off',
      subtitle: 'Pay via UPI on SkipQ at participating supermarkets above ₹999',
      ctaLabel: 'Explore Offers',
      targetUrl: 'https://skipq.in/offers',
      targetCategory: 'Grocery',
      isActive: true,
      impressions: 1420,
      clicks: 96,
      cpmRate: 150,
      createdAt: new Date().toISOString()
    });

    this.releases.set('rel-android-1', {
      id: 'rel-android-1',
      platform: 'android',
      latestVer: '1.2.0',
      minVer: '1.0.0',
      updateMode: 'OPTIONAL',
      releaseNotes: 'Faster barcode scanner, offline e-bill caching, and UPI stability fixes.',
      playStoreUrl: 'https://play.google.com/store/apps/details?id=in.skipq.app',
      apkDirectUrl: 'https://skipq.in/downloads/skipq-v1.2.0.apk',
      isActive: true,
      publishedAt: new Date().toISOString()
    });

    this.addSyncLog(s1.id, 'BOOT', 'SkipQ core repository seeded with DM & VM stores', '200 OK', 12);
    this.persist();
  }

  nextBillNumber(): string {
    return `SQ-2026-${this.orderSeq++}`;
  }

  nextFlagId(): string {
    return `FLG-${this.flagSeq++}`;
  }

  addSyncLog(storeId: string, event: string, detail: string, status: string, latencyMs: number): void {
    const store = this.stores.get(storeId);
    this.syncLogs.unshift({
      id: `log-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      storeId,
      storeName: store?.name ?? 'SkipQ Platform',
      event,
      detail,
      status,
      latencyMs,
      createdAt: new Date().toISOString()
    });
    if (this.syncLogs.length > 200) this.syncLogs.pop();
    this.persist();
  }

  // Anonymized DPDP-safe cross-store trust summary (never exposes raw phone/email across malls!)
  getTrustSummary(userId: string) {
    const active = [...this.flags.values()].filter((f) => f.userId === userId && f.status !== 'CLEARED');
    const count = active.length;
    const storeNames = [...new Set(active.map((f) => f.storeName))];
    const tier = count === 0 ? 'TRUSTED' : count === 1 ? 'WATCHLIST' : 'HIGH_RISK';
    return { activeFlags: count, tier, flaggedStoresCount: storeNames.length, flaggedStoreNames: storeNames };
  }
}

export const db = new SkipQRepository();
