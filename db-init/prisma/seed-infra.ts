/**
 * First-time production seed for booking-infra.
 *
 * The data snapshot in `seed-data.json` was exported from the reference
 * PostgreSQL database (local container `auth_postgres`, database
 * `booking_project`). It contains the master data only:
 * permissions, roles, users, providers, vehicles, hotels, coordinates,
 * homepage banners, about-page content, tours, tour prices, tour categories
 * and itineraries.
 *
 * Route prices (the "Tour Price" page) are NOT in the snapshot. They are
 * generated from each tour's `adultPrice` so a fresh deployment has a populated
 * transportation-provider price list:
 *
 *   price = tour.adultPrice × seatFactor × providerFactor × tourTypeFactor
 *
 * Company Fleet is always 0 VND (in-house transport is free to the company).
 *
 * The seed is idempotent enough for a first deployment: core rows are
 * upserted, nested rows (itinerary / role permissions / category links) are
 * refreshed from the snapshot. It never deletes bookings or assignments.
 */
import {
  AuthProvider,
  Prisma,
  PrismaClient,
  RoleType,
  type DurationUnit,
  type TourType,
} from '@prisma/client';
import * as bcrypt from 'bcrypt';
import * as fs from 'fs';
import * as path from 'path';
import sharp from 'sharp';
import seedData from './seed-data.json';

const prisma = new PrismaClient();
const data: any = seedData;

const BACKEND_URL = (
  process.env.BACKEND_URL ||
  process.env.PUBLIC_BASE_URL ||
  'http://localhost:4000'
).replace(/\/+$/, '');
const resolvePublicUrl = (value?: string | null) =>
  value && value.startsWith('/') ? `${BACKEND_URL}${value}` : (value ?? null);
const UPLOADS_ROOT = path.join(process.cwd(), 'uploads');
const BANNERS_ROOT = path.join(UPLOADS_ROOT, 'banners');
const BANNER_SEED_ROOT = path.join(
  process.cwd(),
  'prisma',
  'seed-assets',
  'banners',
);

const toDate = (value?: string | null) =>
  value ? new Date(value) : null;

const escapeXml = (value: string) =>
  value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');

const THUMBNAIL_PALETTES = [
  { from: '#0ea5e9', to: '#2563eb' },
  { from: '#14b8a6', to: '#0d9488' },
  { from: '#f59e0b', to: '#ea580c' },
  { from: '#8b5cf6', to: '#6d28d9' },
  { from: '#ec4899', to: '#be123c' },
  { from: '#22c55e', to: '#15803d' },
];

/**
 * Generate a local placeholder cover for a tour. The app serves
 * /uploads/tours/{id}/thumbnail.webp from the shared uploads volume, so the
 * fresh deployment does not end up with broken image URLs.
 */
async function seedTourThumbnail(
  tourId: string,
  code: string,
  name: string,
  index: number,
): Promise<string | null> {
  const folder = path.join(UPLOADS_ROOT, 'tours', tourId);
  const file = path.join(folder, 'thumbnail.webp');
  const publicUrl = `${BACKEND_URL}/uploads/tours/${tourId}/thumbnail.webp`;

  try {
    if (fs.existsSync(file)) return publicUrl;

    await fs.promises.mkdir(folder, { recursive: true });
    const { from, to } = THUMBNAIL_PALETTES[index % THUMBNAIL_PALETTES.length];
    const svg =
      `<svg width="800" height="600" xmlns="http://www.w3.org/2000/svg">` +
      `<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">` +
      `<stop offset="0%" stop-color="${from}"/>` +
      `<stop offset="100%" stop-color="${to}"/>` +
      `</linearGradient></defs>` +
      `<rect width="800" height="600" fill="url(#g)"/>` +
      `<circle cx="680" cy="120" r="140" fill="rgba(255,255,255,0.10)"/>` +
      `<circle cx="120" cy="500" r="180" fill="rgba(255,255,255,0.08)"/>` +
      `<text x="400" y="280" font-family="Arial, sans-serif" font-size="48" font-weight="700" fill="#ffffff" text-anchor="middle">${escapeXml(code)}</text>` +
      `<text x="400" y="340" font-family="Arial, sans-serif" font-size="22" fill="rgba(255,255,255,0.9)" text-anchor="middle">${escapeXml(name)}</text>` +
      `</svg>`;

    await sharp(Buffer.from(svg)).resize(800, 600).webp({ quality: 85 }).toFile(file);
    return publicUrl;
  } catch (error) {
    console.warn(
      `⚠️  Could not create thumbnail for ${code}: ${(error as Error).message}`,
    );
    return null;
  }
}

// ── Fake provider price rules ───────────────────────────────────────────
const SEAT_FACTOR: Record<number, number> = {
  7: 1.25,
  12: 1.5,
  16: 1.8,
  29: 2.5,
  45: 3.2,
};

const PROVIDER_FACTOR: Record<string, number> = {
  'demo-provider': 0.92,
  'prov-hanoi-travel': 1.0,
  'prov-mekong-v2': 1.08,
};

function roundVnd(value: number): number {
  return Math.round(value / 10_000) * 10_000;
}

function fakeRoutePrice(
  tour: { adultPrice: number; durationDays: number | null; type: string },
  vehicle: { capacity: number | null },
  providerId: string,
): number {
  const base = Math.max(Number(tour.adultPrice ?? 0), 500_000);
  const capacity = vehicle.capacity ?? 12;
  const tourTypeFactor = tour.type === 'PRIVATE_TOUR' ? 1.15 : 1;
  const raw =
    base *
    (SEAT_FACTOR[capacity] ?? SEAT_FACTOR[12]) *
    (PROVIDER_FACTOR[providerId] ?? 1) *
    tourTypeFactor;
  return Math.max(0, roundVnd(raw));
}

async function main() {
  const adminEmail = process.env.SEED_ADMIN_EMAIL || 'admin@booking.local';
  const adminPassword = process.env.SEED_ADMIN_PASSWORD || 'admin123';
  const seedAdminPasswordProvided =
    typeof process.env.SEED_ADMIN_PASSWORD === 'string' &&
    process.env.SEED_ADMIN_PASSWORD.length > 0;
  const [adminHash, demoHash] = await Promise.all([
    bcrypt.hash(adminPassword, 10),
    bcrypt.hash('demo123', 10),
  ]);

  // ── Permissions ───────────────────────────────────────────────────────
  const permissionIdByCode = new Map<string, string>();
  for (const permission of data.permissions) {
    const saved = await prisma.permission.upsert({
      where: { code: permission.code },
      update: { name: permission.name, group: permission.group },
      create: permission,
    });
    permissionIdByCode.set(saved.code, saved.id);
  }
  console.log(`✅ Permissions: ${permissionIdByCode.size}`);

  // ── Roles + role permissions ──────────────────────────────────────────
  const roleIdByName = new Map<string, string>();
  for (const role of data.roles) {
    const saved = await prisma.role.upsert({
      where: { name: role.name },
      update: { description: role.description, isSystem: role.isSystem },
      create: {
        name: role.name,
        description: role.description,
        isSystem: role.isSystem,
      },
    });
    roleIdByName.set(saved.name, saved.id);

    await prisma.rolePermission.deleteMany({ where: { roleId: saved.id } });
    const permissionIds = role.permissions
      .map((code: string) => permissionIdByCode.get(code))
      .filter((id): id is string => Boolean(id));
    if (permissionIds.length) {
      await prisma.rolePermission.createMany({
        data: permissionIds.map((permissionId) => ({
          roleId: saved.id,
          permissionId,
        })),
        skipDuplicates: true,
      });
    }
  }
  console.log(`✅ Roles: ${roleIdByName.size}`);

  // ── Settlement categories ─────────────────────────────────────────────
  for (const category of data.settlementCategories) {
    await prisma.settlementCategory.upsert({
      where: { code: category.code },
      update: {
        name: category.name,
        flowType: category.flowType,
        isSystem: category.isSystem,
      },
      create: category,
    });
  }

  // ── Transportation providers + vehicles ───────────────────────────────
  const providerById = new Map<string, any>();
  for (const provider of data.providers) {
    const saved = await prisma.transportationProvider.upsert({
      where: { id: provider.id },
      update: {
        name: provider.name,
        isCompany: provider.isCompany,
        assignmentMode: provider.assignmentMode,
      },
      create: provider,
    });
    providerById.set(saved.id, saved);
  }
  console.log(`✅ Providers: ${providerById.size}`);

  for (const vehicle of data.vehicles) {
    await prisma.vehicle.upsert({
      where: { id: vehicle.id },
      update: {
        plateNumber: vehicle.plateNumber,
        capacity: vehicle.capacity,
        brand: vehicle.brand,
        providerId: vehicle.providerId,
      },
      create: vehicle,
    });
  }
  console.log(`✅ Vehicles: ${data.vehicles.length}`);

  // ── Hotels ────────────────────────────────────────────────────────────
  const hotelIdByName = new Map<string, string>();
  for (const hotel of data.hotels) {
    const saved = await prisma.hotel.upsert({
      where: { name: hotel.name },
      update: {
        contactName: hotel.contactName,
        phone: hotel.phone,
        email: hotel.email,
        address: hotel.address,
        commissionPercent: hotel.commissionPercent,
        isActive: hotel.isActive,
      },
      create: hotel,
    });
    hotelIdByName.set(saved.name, saved.id);
  }
  console.log(`✅ Hotels: ${hotelIdByName.size}`);

  // ── Users + roles + guide/driver profiles ────────────────────────────
  for (const user of data.users) {
    const isSeedAdmin = user.email === adminEmail;
    const passwordHash =
      user.authProvider === 'GOOGLE'
        ? null
        : isSeedAdmin
          ? adminHash
          : demoHash;
    const hotelId = user.hotelName
      ? (hotelIdByName.get(user.hotelName) ?? null)
      : null;

    const saved = await prisma.user.upsert({
      where: { email: user.email },
      update: {
        name: user.name,
        role: user.role as RoleType,
        authProvider: user.authProvider as AuthProvider,
        isActive: user.isActive,
        providerId: user.providerId,
        hotelId,
        storageQuotaMb: user.storageQuotaMb,
      },
      create: {
        email: user.email,
        name: user.name,
        passwordHash,
        role: user.role as RoleType,
        authProvider: user.authProvider as AuthProvider,
        isActive: user.isActive,
        providerId: user.providerId,
        hotelId,
        storageQuotaMb: user.storageQuotaMb,
      },
    });

    await prisma.userRole.deleteMany({ where: { userId: saved.id } });
    const roleIds = user.roles
      .map((name: string) => roleIdByName.get(name))
      .filter((id): id is string => Boolean(id));
    if (roleIds.length) {
      await prisma.userRole.createMany({
        data: roleIds.map((roleId: string) => ({
          userId: saved.id,
          roleId,
        })),
        skipDuplicates: true,
      });
    }

    if (user.guide) {
      await prisma.guideProfile.upsert({
        where: { userId: saved.id },
        update: user.guide,
        create: { userId: saved.id, ...user.guide },
      });
    }
    if (user.driver) {
      await prisma.driverProfile.upsert({
        where: { userId: saved.id },
        update: user.driver,
        create: { userId: saved.id, ...user.driver },
      });
    }
  }
  console.log(`✅ Users: ${data.users.length}`);

  // The seed admin may be an env-provided address that is not in the snapshot
  // (the production .env uses SEED_ADMIN_EMAIL). Always keep that account.
  const adminRoleId = roleIdByName.get('ADMIN');
  if (adminRoleId) {
    let admin = await prisma.user.findUnique({ where: { email: adminEmail } });
    if (!admin) {
      admin = await prisma.user.create({
        data: {
          email: adminEmail,
          name: 'System Admin',
          passwordHash: adminHash,
          authProvider: AuthProvider.LOCAL,
          role: RoleType.ADMIN,
          isActive: true,
        },
      });
    } else {
      const adminUpdate: Prisma.UserUpdateInput = {};

      if (admin.role !== RoleType.ADMIN) {
        adminUpdate.role = RoleType.ADMIN;
      }

      // db-init always passes SEED_ADMIN_PASSWORD from the
      // booking-seed-admin-password Jenkins credential. Reset the password on
      // every seed so the documented credential is guaranteed to work.
      // Local runs without SEED_ADMIN_PASSWORD only fill a missing password.
      if (seedAdminPasswordProvided || !admin.passwordHash) {
        adminUpdate.passwordHash = adminHash;
        adminUpdate.authProvider = AuthProvider.LOCAL;
        adminUpdate.isActive = true;
      }

      if (Object.keys(adminUpdate).length > 0) {
        admin = await prisma.user.update({
          where: { id: admin.id },
          data: adminUpdate,
        });
      }
    }
    await prisma.userRole.upsert({
      where: { userId_roleId: { userId: admin.id, roleId: adminRoleId } },
      update: {},
      create: { userId: admin.id, roleId: adminRoleId },
    });
    console.log(`✅ Seed admin ready: ${adminEmail}`);
  }

  // ── Hotel pickup coordinates ──────────────────────────────────────────
  for (const coordinate of data.coordinates) {
    await prisma.coordinate.upsert({
      where: { address: coordinate.address },
      update: coordinate,
      create: coordinate,
    });
  }
  console.log(`✅ Coordinates: ${data.coordinates.length}`);

  // ── Company profile (singleton) ───────────────────────────────────────
  if (data.company) {
    const company = {
      ...data.company,
      name: String(data.company.name ?? '').trim(),
      // A localhost logo URL is meaningless on a fresh server; the team can
      // upload the real logo from the Company Profile page after deploy.
      logoUrl: null,
    };
    const existing = await prisma.companyProfile.findFirst();
    if (existing) {
      await prisma.companyProfile.update({
        where: { id: existing.id },
        data: company,
      });
    } else {
      await prisma.companyProfile.create({
        data: { id: 'default-company', ...company },
      });
    }
    console.log('✅ Company profile');
  }

  // ── System settings ───────────────────────────────────────────────────
  for (const setting of data.settings) {
    await prisma.systemSetting.upsert({
      where: { key: setting.key },
      update: { value: setting.value },
      create: setting,
    });
  }
  console.log(`✅ System settings: ${data.settings.length}`);

  // ── Homepage banners ──────────────────────────────────────────────────
  // The uploaded banner images are content, so only seed them when the table
  // is empty. An operator who already added banners in production keeps them.
  if (Array.isArray(data.banners) && data.banners.length) {
    const existingBanners = await prisma.banner.count();
    if (existingBanners > 0) {
      console.log(`✅ Banners: ${existingBanners} existing kept`);
    } else {
      await fs.promises.mkdir(BANNERS_ROOT, { recursive: true });
      let seededBanners = 0;
      for (const banner of data.banners) {
        const source = path.join(BANNER_SEED_ROOT, banner.fileName);
        if (!fs.existsSync(source)) {
          console.warn(`⚠️  Banner asset not found: ${banner.fileName}`);
          continue;
        }

        const storageKey = `banners/${banner.fileName}`;
        await fs.promises.copyFile(source, path.join(UPLOADS_ROOT, storageKey));
        await prisma.banner.create({
          data: {
            imageUrl: `${BACKEND_URL}/uploads/${storageKey}`,
            storageKey,
            title: banner.title ?? null,
            sortOrder: banner.sortOrder ?? 0,
            isActive: banner.isActive ?? true,
          },
        });
        seededBanners += 1;
      }
      console.log(`✅ Banners: ${seededBanners}`);
    }
  }

  // ── About page content ──────────────────────────────────────────────
  // Seeded once, then owned by the admin dashboard. Never overwrite edits.
  if (data.aboutPage || data.aboutSlides || data.aboutModules) {
    const existingAbout = await prisma.aboutPage.findUnique({
      where: { id: 'default' },
    });
    if (existingAbout) {
      console.log('✅ About page: existing content kept');
    } else {
      if (data.aboutPage) {
        await prisma.aboutPage.create({
          data: {
            ...data.aboutPage,
            id: 'default',
            bannerUrl: resolvePublicUrl(data.aboutPage.bannerUrl),
          },
        });
      }

      const slides = (data.aboutSlides ?? []).map((slide: any) => ({
        ...slide,
        url: resolvePublicUrl(slide.url),
      }));
      if (slides.length) {
        await prisma.aboutSlide.createMany({ data: slides });
      }

      const modules = data.aboutModules ?? [];
      if (modules.length) {
        await prisma.aboutModule.createMany({ data: modules });
      }

      console.log(
        `✅ About page: ${slides.length} slides, ${modules.length} modules`,
      );
    }
  }

  // ── Tour categories ───────────────────────────────────────────────────
  const categoryIdBySlug = new Map<string, string>();
  for (const category of data.categories) {
    const saved = await prisma.tourCategory.upsert({
      where: { slug: category.slug },
      update: {
        name: category.name,
        description: category.description,
        sortOrder: category.sortOrder,
        isActive: category.isActive,
      },
      create: {
        name: category.name,
        slug: category.slug,
        description: category.description,
        sortOrder: category.sortOrder,
        isActive: category.isActive,
      },
    });
    categoryIdBySlug.set(saved.slug, saved.id);
  }
  console.log(`✅ Tour categories: ${categoryIdBySlug.size}`);

  // ── Tours + prices + itineraries + category links ─────────────────────
  const tourIdByCode = new Map<string, string>();
  for (const [index, tour] of data.tours.entries()) {
    const {
      code,
      typePrices,
      privatePaxPrices,
      itineraries,
      departures,
      gallery,
      categories,
      thumbnailUrl: _snapshotThumbnail,
      ...tourFields
    } = tour;

    // Seed the row first so the generated image can use the real tour id.
    // The snapshot's thumbnail URL points at the old database's host/id, so it
    // is deliberately not copied.
    const saved = await prisma.tour.upsert({
      where: { code },
      update: {
        ...tourFields,
        type: tour.type as TourType,
        durationUnit: tour.durationUnit as DurationUnit | null,
        freeCancellationUnit: tour.freeCancellationUnit as DurationUnit | null,
        promotionStartsAt: toDate(tour.promotionStartsAt),
        promotionEndsAt: toDate(tour.promotionEndsAt),
      },
      create: {
        code,
        ...tourFields,
        type: tour.type as TourType,
        durationUnit: tour.durationUnit as DurationUnit | null,
        freeCancellationUnit: tour.freeCancellationUnit as DurationUnit | null,
        promotionStartsAt: toDate(tour.promotionStartsAt),
        promotionEndsAt: toDate(tour.promotionEndsAt),
        thumbnailUrl: null,
      },
    });
    tourIdByCode.set(saved.code, saved.id);

    const thumbnailUrl = await seedTourThumbnail(
      saved.id,
      code,
      tour.name,
      index,
    );
    if (thumbnailUrl) {
      await prisma.tour.update({
        where: { id: saved.id },
        data: { thumbnailUrl },
      });
    }

    for (const price of typePrices) {
      await prisma.tourTypePrice.upsert({
        where: {
          tourId_type: { tourId: saved.id, type: price.type as TourType },
        },
        update: {
          adultPrice: price.adultPrice,
          childPrice: price.childPrice,
          infantPrice: price.infantPrice,
          currency: price.currency,
        },
        create: {
          tourId: saved.id,
          type: price.type as TourType,
          adultPrice: price.adultPrice,
          childPrice: price.childPrice,
          infantPrice: price.infantPrice,
          currency: price.currency,
        },
      });
    }

    for (const price of privatePaxPrices) {
      await prisma.tourPrivatePaxPrice.upsert({
        where: { tourId_pax: { tourId: saved.id, pax: price.pax } },
        update: {
          pricePerPerson: price.pricePerPerson,
          currency: price.currency,
        },
        create: {
          tourId: saved.id,
          pax: price.pax,
          pricePerPerson: price.pricePerPerson,
          currency: price.currency,
        },
      });
    }

    await prisma.tourItinerary.deleteMany({ where: { tourId: saved.id } });
    if (itineraries.length) {
      await prisma.tourItinerary.createMany({
        data: itineraries.map((item: any) => ({ ...item, tourId: saved.id })),
      });
    }

    await prisma.tourDeparture.deleteMany({ where: { tourId: saved.id } });
    if (departures.length) {
      await prisma.tourDeparture.createMany({
        data: departures.map((item: any) => ({
          ...item,
          departureDate: new Date(item.departureDate),
          tourId: saved.id,
        })),
      });
    }

    await prisma.tourGallery.deleteMany({ where: { tourId: saved.id } });
    if (gallery.length) {
      await prisma.tourGallery.createMany({
        data: gallery.map((item: any) => ({ ...item, tourId: saved.id })),
      });
    }

    await prisma.tourCategoryLink.deleteMany({ where: { tourId: saved.id } });
    const links = categories
      .map((item: any) => {
        const categoryId = categoryIdBySlug.get(item.slug);
        return categoryId
          ? { tourId: saved.id, categoryId, isPrimary: item.isPrimary }
          : null;
      })
      .filter(
        (item: any): item is { tourId: string; categoryId: string; isPrimary: boolean } =>
          Boolean(item),
      );
    if (links.length) {
      await prisma.tourCategoryLink.createMany({ data: links });
    }
  }
  console.log(`✅ Tours: ${tourIdByCode.size}`);

  // ── Tour prices for transportation providers (fake, based on tour price) ─
  const routeRows: Array<{
    tourId: string;
    providerId: string;
    vehicleId: string;
    price: number;
  }> = [];
  const seededProviderIds = new Set(data.providers.map((p: any) => p.id));

  for (const provider of data.providers) {
    const providerVehicles = data.vehicles.filter(
      (v: any) => v.providerId === provider.id,
    );
    for (const tour of data.tours) {
      const tourId = tourIdByCode.get(tour.code);
      if (!tourId) continue;
      for (const vehicle of providerVehicles) {
        routeRows.push({
          tourId,
          providerId: provider.id,
          vehicleId: vehicle.id,
          price: provider.isCompany
            ? 0
            : fakeRoutePrice(tour, vehicle, provider.id),
        });
      }
    }
  }

  // Fill only the missing combinations. A price manually changed by an
  // operator (or a provider created later) is never overwritten or deleted.
  const existingRoutePrices = await prisma.routePrice.findMany({
    where: { providerId: { in: [...seededProviderIds] } },
    select: { tourId: true, providerId: true, vehicleId: true },
  });
  const pricedKeys = new Set(
    existingRoutePrices.map((row) => `${row.tourId}|${row.providerId}|${row.vehicleId}`),
  );
  const missingRouteRows = routeRows.filter(
    (row) => !pricedKeys.has(`${row.tourId}|${row.providerId}|${row.vehicleId}`),
  );
  if (missingRouteRows.length) {
    await prisma.routePrice.createMany({ data: missingRouteRows });
  }
  console.log(
    `✅ Tour prices (route prices): ${routeRows.length} combinations, ` +
      `${missingRouteRows.length} inserted, ${existingRoutePrices.length} kept`,
  );

  console.log(
    `\n🎉 booking-infra seed complete — ${data.users.length} users, ` +
      `${data.tours.length} tours, ${data.coordinates.length} coordinates, ` +
      `${routeRows.length} provider tour prices.`,
  );
}

main()
  .catch((error) => {
    console.error(error);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
