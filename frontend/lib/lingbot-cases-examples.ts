// Example scenarios sourced from the "lingbot-cases" corpus
// (case1/{0036,0038}, case2/{1012}).
//
// The scene DATA lives one-file-per-example under ./lingbot-cases/<slug>.json
// (slug = the example's kebab-cased name) — this module is just the loader /
// manifest: it imports each JSON and exports the ordered list the rest of the
// app consumes (LINGBOT_CASES_EXAMPLE_LIST). To edit a scene, edit its JSON; to
// add one, drop a new <slug>.json into ./lingbot-cases/ and add it below.
//
// Each JSON conforms to StructuredExample (see lingbot-world-prompts.ts) and is
// authored in layered-composition form: base.default = POV/motion-agnostic
// world identity (subject + environment + style); camera.default.{static,
// dynamic} = framing selected by WASD state (static orbits look-input around
// the centred subject, dynamic is rear-view tracking); movement.default.
// {static,dynamic} = idle vs. forward motion; each non-jump action slot
// (keys 1..9) is one append-mode event clause. composePrompt() concatenates
// the active selection at runtime. Source images live at
// public/lingbot-cases/<id>.jpg.

import type { StructuredExample } from "@/lib/lingbot-world-prompts";

import noirAlleyPatrol from "./lingbot-cases/noir-alley-patrol.json";
import battlefieldHorseman from "./lingbot-cases/battlefield-horseman.json";
import jetSkiCruise from "./lingbot-cases/jet-ski-cruise.json";

const LOCAL_EXAMPLES: StructuredExample[] = [
 {id:"local-starry", name:"Starry golden lake", description:"Night lake with a golden tree; AI-created starting reference.", image:{label:"Starry lake",src:"/api/scenes/starry/image"}, scene:{base:{default:"An immense blue lake stretches to the horizon beneath a starry night sky. A single tree with golden leaves stands in the water, its crown illuminated by soft heavenly light. Stars and golden light reflect on gentle ripples. A soft wind stirs the leaves."},camera:{default:{static:"A steady first-person view of the lake.",dynamic:"First-person exploration with smooth coherent camera motion."}},movement:{default:{static:"The camera holds position.",dynamic:"The viewer travels across the water."}},events:[{name:"Fog",detail:"A thin mist slowly drifts across the blue water."},{name:"Wind",detail:"A soft breeze stirs the golden leaves and ripples the lake."}]}},
 {id:"local-lake",name:"Daylight lake",description:"Original upstream lake scene.",image:{label:"Lake",src:"/api/scenes/lake/image"},scene:{base:{default:"A serene lakeside scene with a lone tree standing in calm water, surrounded by distant snow-capped mountains under a bright blue sky with drifting white clouds. Gentle ripples reflect the tree and sky."},camera:{default:{static:"A steady first-person view.",dynamic:"Smooth first-person camera exploration."}},movement:{default:{static:"The camera holds position.",dynamic:"The viewer moves through the scene."}},events:[]}}
];

// The display order of the example chips. Add new examples here.
export const LINGBOT_CASES_EXAMPLE_LIST: StructuredExample[] = [
  ...LOCAL_EXAMPLES,
  noirAlleyPatrol,
  battlefieldHorseman,
  jetSkiCruise,
] as StructuredExample[];
