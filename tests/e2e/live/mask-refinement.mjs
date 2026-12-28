#!/usr/bin/env node
import { openLiveSession, requireFixtureId } from "./lib/live-catalog.mjs";
import { changedShare, changedWhere, measureChange, regionDeltas } from "./lib/preview.mjs";
import { createReport } from "./lib/proof.mjs";

const AI_TIMEOUT_MS = 300_000;
const DARKER = { local_Exposure: -2 };
const MIN_CHANGED_SHARE = 0.005;
const MIN_SHARE_IN_REGION = 0.7;
const MAX_LEFT_SHARE = 0.001;
const MAX_CORE_CHANGE = 0.01;
const FACE = { name: "core", x0: 0.4, y0: 0.35, x1: 0.6, y1: 0.6 };
const ROOF = { x: 0.085, y: 0.8, width: 0.51, height: 0.2 };
const REFINED = { feather: 20, edge: -20 };
const STORED = { Feather: 0.210122, EdgeShift: -2 };

const report = createReport("Feather and Edge of AI selections (mask-refinement)");
const { session, marker } = await openLiveSession();
const TIMEOUT = { timeoutMs: AI_TIMEOUT_MS };
const data = async (name, args) => (await session.toolOrThrow(name, args, TIMEOUT)).data;
const copies = [];

async function freshCopy(key) {
  const [copy] = (
    await data("create_virtual_copies", {
      photo_ids: [String(requireFixtureId(marker, key))],
      copy_name: `LRAGENT live refine ${key}`,
    })
  ).copies;
  copies.push(String(copy.copy_photo_id));
  return String(copy.copy_photo_id);
}

const masksOf = async (photoId) =>
  (await data("get_develop_settings", { photo_ids: [photoId], keys: ["MaskGroupBasedCorrections"] })).photos[0].settings
    .MaskGroupBasedCorrections ?? [];
const storedTool = (masks, toolId) =>
  masks.flatMap((mask) => mask.CorrectionMasks).find(({ MaskID }) => String(MaskID) === String(toolId));
const listedTools = async (photoId) =>
  (await data("list_masks", { photo_ids: [photoId] })).masks.flatMap((m) => m.tools);
const holds = (component, stored) =>
  Object.entries(stored).every(([key, value]) => Math.abs((component?.[key] ?? 0) - value) < 1e-5);

try {
  for (const { key, type, extra } of [
    { key: "people_photo", type: "subject", extra: {} },
    { key: "people_photo", type: "background", extra: {} },
    { key: "people_photo", type: "people", extra: { parts: ["face_skin"] } },
    { key: "arw_14bit", type: "sky", extra: {} },
    { key: "arw_14bit", type: "landscape", extra: { categories: ["architecture"] } },
    { key: "arw_14bit", type: "object", extra: { box: ROOF } },
  ]) {
    const photo = await freshCopy(key);
    const made = await session.tool("create_mask", { photo_ids: [photo], type, ...extra }, TIMEOUT);
    const [tool] = await listedTools(photo);
    const before = storedTool(await masksOf(photo), tool?.id);
    const answer =
      tool &&
      (await session.tool("refine_mask", { photo_ids: [photo], tool_id: String(tool.id), ...REFINED }, TIMEOUT));
    const after = storedTool(await masksOf(photo), tool?.id);
    const [listed] = await listedTools(photo);
    report.check(
      `${type}: both sliders are stored, listed and leave the computed selection alone`,
      made.outcome === "done" &&
        answer?.outcome === "done" &&
        tool.feather === 0 &&
        tool.edge === 0 &&
        holds(after, STORED) &&
        listed.feather === REFINED.feather &&
        listed.edge === REFINED.edge &&
        Boolean(before.MaskDigest) &&
        before.MaskDigest === after.MaskDigest,
      { made: made.envelope, answer: answer?.envelope, tool, listed, before, after },
    );
  }

  const photo = await freshCopy("people_photo");
  const landing = await measureChange(session, photo, () =>
    data("create_mask", { photo_ids: [photo], type: "subject", adjustments: DARKER }),
  );
  const inside = changedWhere(landing.before, landing.after, { direction: "darker" });
  const outside = (fx, fy) => !inside(fx, fy);
  const plain = landing.after;
  const [tool] = await listedTools(photo);
  const target = { photo_ids: [photo], tool_id: String(tool.id) };
  const refined = async (values) => {
    let answer;
    const { after } = await measureChange(session, photo, async () => {
      answer = await session.tool("refine_mask", { ...target, ...values }, TIMEOUT);
    });
    report.preview(JSON.stringify(values), after);
    return {
      outcome: answer.outcome,
      ...regionDeltas(plain, after, [FACE]),
      darker: changedShare(plain, after, outside, { direction: "darker" }),
      brighter: changedShare(plain, after, inside, { direction: "brighter" }),
    };
  };
  const moved = ({ changed, inside: share }) => changed >= MIN_CHANGED_SHARE && share >= MIN_SHARE_IN_REGION;
  const grown = ({ changed, inside: share }) => changed * share >= MIN_CHANGED_SHARE;
  const coreKept = ({ core }) => Math.abs(core) < MAX_CORE_CHANGE;
  const still = ({ changed }) => changed < MIN_CHANGED_SHARE;

  const wider = await refined({ edge: 50 });
  report.check("edge 50 expands the selection", grown(wider.darker) && still(wider.brighter) && coreKept(wider), wider);
  const tighter = await refined({ edge: -50 });
  report.check(
    "edge -50 shrinks the selection",
    moved(tighter.brighter) && still(tighter.darker) && coreKept(tighter),
    tighter,
  );
  const softer = await refined({ edge: 0, feather: 100 });
  report.check(
    "feather 100 softens the edge both ways",
    moved(softer.darker) && moved(softer.brighter) && coreKept(softer),
    softer,
  );
  const cleared = await refined({ feather: 0 });
  report.check(
    "both sliders at 0 render the selection as computed",
    cleared.outcome === "done" && cleared.darker.changed + cleared.brighter.changed < MAX_LEFT_SHARE,
    cleared,
  );

  await data("refine_mask", { ...target, ...REFINED });
  const [mask] = (await data("list_masks", { photo_ids: [photo] })).masks;
  const adjusted = await session.tool(
    "set_mask_adjustments",
    {
      photo_ids: [photo],
      mask_id: String(mask.id),
      adjustments: { local_Contrast: 10 },
    },
    TIMEOUT,
  );
  await data("describe_develop_keys", { photo_ids: [photo], mask_id: String(mask.id) });
  report.check(
    "a slider write and opening the mask in Develop keep both values",
    adjusted.outcome === "done" && holds(storedTool(await masksOf(photo), tool.id), STORED),
    { answer: adjusted.envelope, stored: storedTool(await masksOf(photo), tool.id) },
  );

  const inverted = await session.tool(
    "invert_mask",
    { photo_ids: [photo], mask_id: String(mask.id), mode: "copy" },
    TIMEOUT,
  );
  const copied = (await data("list_masks", { photo_ids: [photo] })).masks.find(
    ({ id }) => String(id) === String(inverted.data?.mask_id),
  )?.tools[0];
  report.check(
    "an inverted copy carries both values",
    inverted.outcome === "done" && copied?.feather === REFINED.feather && copied?.edge === REFINED.edge,
    { answer: inverted.envelope, copied },
  );

  const gradient = await data("create_gradient_mask", {
    photo_ids: [photo],
    shape: "radial",
    center: { x: 0.5, y: 0.5 },
    width: 0.3,
    height: 0.3,
  });
  const beforeRefusal = await masksOf(photo);
  const refused = await session.tool(
    "refine_mask",
    { photo_ids: [photo], tool_id: String(gradient.tool_id), feather: 10 },
    TIMEOUT,
  );
  report.check(
    "a radial gradient is refused and nothing changes",
    refused.outcome === "failed" && JSON.stringify(await masksOf(photo)) === JSON.stringify(beforeRefusal),
    { answer: refused.envelope },
  );
  report.finish();
} finally {
  if (copies.length > 0) await session.tool("remove_photos_from_catalog", { photo_ids: copies, confirm: true });
  await session.stop();
}
