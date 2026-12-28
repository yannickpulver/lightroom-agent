#!/usr/bin/env node
import { openLiveSession, requireFixtureId } from "./lib/live-catalog.mjs";
import { MARKER_DISCS } from "./lib/patterns.mjs";
import {
  changeCentroid,
  changedShare,
  colorCentroid,
  fetchStablePixels,
  measureChange,
  rectangleInside,
} from "./lib/preview.mjs";
import { createReport } from "./lib/proof.mjs";

const AI_TIMEOUT_MS = 300_000;
const SIZE = 1024;
const DARKER = { local_Exposure: -2 };
const BOX_HALF_EDGE = 0.03;
const MAX_CENTRE_ERROR = 0.02;
const MIN_SHARE_IN_BOX = 0.7;
const MIN_CHANGED_SHARE = 0.0003;
const RED = MARKER_DISCS.find((disc) => disc.name === "red").color;
const ROOF = { x: 0.085, y: 0.8, width: 0.51, height: 0.2 };
const CROP = { rectangle: { left: 0.15, top: 0.1, right: 0.92, bottom: 0.9 }, angle: 8 };

const report = createReport("Objects masks from a box on the displayed picture (object-mask)");
const { session, marker } = await openLiveSession();
const data = async (name, args) => (await session.toolOrThrow(name, args, { timeoutMs: AI_TIMEOUT_MS })).data;
const copies = [];

async function freshCopy(key) {
  const [copy] = (
    await data("create_virtual_copies", {
      photo_ids: [String(requireFixtureId(marker, key))],
      copy_name: `LRAGENT live object ${key}`,
    })
  ).copies;
  copies.push(String(copy.copy_photo_id));
  return String(copy.copy_photo_id);
}

const masksOf = async (photoId) =>
  (await data("get_develop_settings", { photo_ids: [photoId], keys: ["MaskGroupBasedCorrections"] })).photos[0].settings
    .MaskGroupBasedCorrections ?? [];

async function createdIn(label, photoId, box) {
  let answer;
  const pixels = await measureChange(
    session,
    photoId,
    async () => {
      answer = await session.tool(
        "create_mask",
        { photo_ids: [photoId], type: "object", box, adjustments: DARKER },
        { timeoutMs: AI_TIMEOUT_MS },
      );
    },
    { size: SIZE },
  );
  const inside = rectangleInside({ x0: box.x, y0: box.y, x1: box.x + box.width, y1: box.y + box.height });
  return {
    answer,
    share: changedShare(pixels.before, pixels.after, inside, { direction: "darker" }),
    centre: changeCentroid(pixels.after, pixels.before),
    previews: {
      before: report.preview(`${label} before`, pixels.before),
      after: report.preview(`${label} after`, pixels.after),
    },
    stored: await masksOf(photoId),
  };
}

const lands = ({ answer, share }) =>
  answer.outcome === "done" && share.changed >= MIN_CHANGED_SHARE && share.inside >= MIN_SHARE_IN_BOX;

try {
  for (const { key, cropped } of [
    { key: "markers_1" },
    { key: "markers_6" },
    { key: "markers_8" },
    { key: "markers_1", cropped: true },
    { key: "markers_6", cropped: true },
  ]) {
    const label = `${key}${cropped ? " cropped at 8°" : ""}`;
    const photoId = await freshCopy(key);
    if (cropped) await data("set_crop", { photo_ids: [photoId], ...CROP });
    const pixels = await fetchStablePixels(session, photoId, { size: SIZE });
    const disc = colorCentroid(pixels, RED);
    if (!disc) throw new Error(`no red disc visible on ${label}`);
    const half = BOX_HALF_EDGE * Math.max(pixels.w, pixels.h);
    const box = {
      x: disc.x - half / pixels.w,
      y: disc.y - half / pixels.h,
      width: (2 * half) / pixels.w,
      height: (2 * half) / pixels.h,
    };
    const { stored, ...seen } = await createdIn(label, photoId, box);
    const error = seen.centre ? Math.hypot(seen.centre.x - disc.x, seen.centre.y - disc.y) : null;
    report.check(
      `${label}: the box around the red disc selects the disc`,
      lands(seen) && error !== null && error <= MAX_CENTRE_ERROR,
      { box, disc, error, ...seen, answer: seen.answer.envelope, gesture: stored[0]?.CorrectionMasks?.[0]?.Gesture },
    );
  }

  const photo = await freshCopy("arw_14bit");
  const { stored, ...roof } = await createdIn("arw_14bit roof", photo, ROOF);
  report.check("arw_14bit: the box around the flat roof selects inside the box", lands(roof), {
    ...roof,
    answer: roof.answer.envelope,
    component: stored[0]?.CorrectionMasks?.[0],
  });

  const [listed] = (await data("list_masks", { photo_ids: [photo] })).masks;
  report.check("list_masks names it object", listed?.tools?.[0]?.subtype === "object", { listed });

  const beside = await session.tool(
    "create_gradient_mask",
    { photo_ids: [photo], shape: "linear", start: { x: 0.5, y: 0.05 }, end: { x: 0.5, y: 0.3 } },
    { timeoutMs: AI_TIMEOUT_MS },
  );
  const [kept] = await masksOf(photo);
  report.check("a guarded write beside the Objects mask is done and keeps it", beside.outcome === "done", {
    answer: beside.envelope,
    before: stored[0],
    after: kept,
  });

  for (const operation of ["add", "subtract", "intersect"]) {
    const combined = await session.tool(
      "combine_mask",
      { photo_ids: [photo], mask_id: String(beside.data?.mask_id), operation, type: "object", box: ROOF },
      { timeoutMs: AI_TIMEOUT_MS },
    );
    const tools = (await data("list_masks", { photo_ids: [photo] })).masks.flatMap((mask) => mask.tools);
    const tool = tools.find(({ id }) => String(id) === String(combined.data?.tool_id));
    report.check(
      `combine_mask ${operation} appends an object`,
      combined.outcome === "done" && tool?.subtype === "object" && tool?.operation === operation,
      { answer: combined.envelope, tool },
    );
  }

  const flat = await freshCopy("flat_gray");
  const nothing = await session.tool(
    "create_mask",
    { photo_ids: [flat], type: "object", box: { x: 0.3, y: 0.3, width: 0.3, height: 0.3 } },
    { timeoutMs: AI_TIMEOUT_MS },
  );
  const left = await masksOf(flat);
  report.check(
    "a box on an even grey frame leaves no mask when Lightroom finds nothing, and one mask when it answers done",
    nothing.outcome === "failed" ? left.length === 0 : nothing.outcome === "done" && left.length === 1,
    { answer: nothing.envelope, left },
  );
  report.finish();
} finally {
  if (copies.length > 0) await session.tool("remove_photos_from_catalog", { photo_ids: copies, confirm: true });
  await session.stop();
}
