# Rig Studio

Rig Studio puts your characters' skeletons to work in the Just Game Engine editor:

- **Rigs** — a 3-D model's rig, saved beside it as `<model>.rig.json`. Its humanoid bones (hips, spine, arms, legs, fingers) are found from their names — Mixamo, Unreal, VRM, Unity, Rigify and Blender names are known — and shown on the model, where you can fix any by hand.
- **Chains** — named runs of bones in a rig: a tail, a wing, a dragon's legs. Clips move between rigs that are not both humanoid chain to chain, by name; a humanoid's tail goes by its chain too. Turn on IK for a leg's chain and its foot stays planted where the clip plants it, whatever the leg's length.
- **Expressions** — named sets of a model's face shapes (morph targets): `happy`, `blink`, `aa`. Set each shape's weight on a slider and see it on the model; a Face Shapes component shows them in the game by name.
- **Springs** — hair, tails and cloth that swing: pick a bone, add a spring down its line, tune how stiff it is and how it falls, and add balls it stays out of. A Spring Bones component runs them in the game.
- **Retargeting** — any humanoid's clips on any other (or any rig's, through its chains): a model's "Retarget its clips…" shows them side by side, played as the game will play them, and exports them as a file of clips beside the target. An animator state can also name another model's clip directly (`assets/anims/mannequin.glb#walk`); the engine retargets it as it loads.
- **Bone masks** — `.bonemask.json` files that animator layers and actions play through: the upper body for a strike over a run, the left arm for a wave. Pick body parts on a figure (they fit every humanoid) or bones in a tree, give each a weight, ramp a weight down a chain, and blend in the model's space so an aim stays on target while the hips sway.
- **2-D skeletons** — `.skeleton2d.json` characters made of parts on bones. In **Rig** mode add bones, put atlas regions on them and order them, add IK (an arm reaching, a leg planting), and make a part bendable — a sleeve that creases at the elbow, a belly that squashes — then paint how much each bone moves it. In **Animate** mode make the skeleton's clips: drag a bone to turn it, press **K** to key the pose, scrub and play. A 2-D Skeleton component draws it in the game, and the Animator plays its clips like any other.

It is an editor plugin: it lives in your project as a dev dependency, and nothing of it reaches a game you ship. The rigs, masks and 2-D skeletons it saves are read by the engine (just_game_engine 2.1).

## Install

From the editor's Asset Store, or:

```sh
just add just_rig_editor
```

## Use

- The **Rig Studio** button on the toolbar, beside the Animator's, opens the selected entity's 2-D skeleton or its model's rig. With nothing selected, it opens what Rig Studio last showed.
- Right-click a `.glb` or `.gltf` model in the Assets dock: **Set up rig…**.
- Drag the edge of a window's side panel to size it. The 3-D views' background colour and ground grid are on the **Rig Studio** page of the editor's settings.
- Right-click a model: **Retarget its clips…**.
- Right-click a folder: **New bone mask**. In the Animator, a layer's **Mask file** names it, and **Edit…** opens it here.
- Right-click a folder: **New 2-D skeleton**; open a `.skeleton2d.json` to edit one.

## Licence

BSD-3-Clause; see [LICENSE](LICENSE).
