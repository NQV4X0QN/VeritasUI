# VeritasUI_Gamepad — the port of WoW Forever's controller UI

`Blizzard/` is generated, never hand-edited. Regenerate it after a Forever patch:

```
python3 ~/.agents/skills/veritasui/scripts/port_forever.py OUT forever_atlases.json \
    <forever>/Blizzard_GamepadActionBars <forever>/Blizzard_GamepadSharedUtility \
    "<forever>/Blizzard_Gamepad=Utility/Bindings/HoldBindings.lua"
```

Sources: Gethe `wow-ui-source`, branch `forever`. Art: `Art/<FileDataID>.blp`, with `AtlasData.lua` generated
from an in-game `C_Texture.GetAtlasInfo` dump of Forever 1.60.1.71427. The BLPs are Forever's files recoloured to
Retail's grey metal palette (owner decision 2026-12-15) by `~/.agents/skills/veritasui/scripts/retail_tint_blp.py
<forever BLPs> Art`: low-saturation browns become grey, saturated colour (highlights, Xbox button colours) is kept.

The tool makes three changes and nothing else:

1. Every global and XML name Blizzard defines in these files gets the prefix `VUIGP_`. That includes
   `GamepadMode` and `GamepadSharedUtility`, so the port runs on its own copy and never writes into Blizzard's
   tables in Retail. `InputUtil` becomes `VUIGP_InputUtil`, our stand-in for the Gamepad UI switch Retail lacks.
2. Forever atlases in XML become the bundled file plus Forever's texture coordinates.
3. Lua `obj:SetAtlas(...)` becomes `VUIGP_SetAtlas(obj, ...)` (see `Atlas.lua`).

Everything the port needs beyond that (button presses through secure bindings, combat-safe resizing, the
`VUIGP_InputUtil` switch, the Edit Mode focus effects) lives in our own files next to `Blizzard/`, never inside it.
