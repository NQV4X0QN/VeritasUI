# VeritasUI_Gamepad — the port of WoW Forever's controller UI

`Blizzard/` is generated, never hand-edited. Regenerate it after a Forever patch:

```
python3 ~/.agents/skills/veritasui/scripts/port_forever.py OUT forever_atlases.json \
    <stage>/Blizzard_InputIcons <stage>/Blizzard_StaticPopupGamepad \
    "<retail>/Blizzard_ActionBar=Shared/ActionButtonUtil.lua,Mainline/ActionButtonUtilOverrides.lua,Shared/ActionButtonSpellAlerts.lua,Shared/ActionButtonSpellAlerts.xml,Shared/ActionButton.lua,Mainline/ActionButtonOverrides.lua,Shared/ActionButtonComponentTemplate.xml,Mainline/ActionButtonTemplate.xml" \
    <forever>/Blizzard_GamepadSharedUtility <forever>/Blizzard_Gamepad <forever>/Blizzard_GamepadTargeting \
    <forever>/Blizzard_GamepadActionBars --strings=forever_strings_needed.json
```
Then delete `Blizzard_Gamepad/UI/FrameReforms/StackSplitFrame.lua`.

Sources: Gethe `wow-ui-source`, branch `forever`, except `Blizzard_ActionBar`, which is Retail's (`live`): our own
copy of the action-button code, so the controller bar's buttons never join Blizzard's shared button lists (they
tainted Blizzard's own buttons' updates, 2026-12-15); its cooldowns use duration objects (PATCHES).
Art: `Art/<FileDataID>.blp`, with `AtlasData.lua` generated
from an in-game `C_Texture.GetAtlasInfo` dump of Forever 1.60.1.71427. The BLPs are Forever's files recoloured to
Retail's grey metal palette (owner decision 2026-12-15) by `~/.agents/skills/veritasui/scripts/retail_tint_blp.py
<forever BLPs> Art`: low-saturation browns become grey, saturated colour (highlights, Xbox button colours) is kept.

What the tool changes (port_forever.py; nothing in `Blizzard/` is edited by hand):

1. Every global and XML name Blizzard defines in these files gets the prefix `VUIGP_`. That includes
   `GamepadMode` and `GamepadSharedUtility`, so the port runs on its own copy and never writes into Blizzard's
   tables in Retail. `InputUtil` becomes `VUIGP_InputUtil`, our stand-in for the Gamepad UI switch Retail lacks.
2. Forever atlases in XML become the bundled file plus Forever's texture coordinates.
3. Lua `obj:SetAtlas(...)` becomes `VUIGP_SetAtlas(obj, ...)`, button state atlases `VUIGP_SetButtonAtlas`, and
   `C_Texture.GetAtlasInfo` `NS.GetAtlasInfo` (see `Atlas.lua`).
4. Override bindings owned by `UIParent` are owned by our `VUIGP_BindingOwner`; FrameControlsManager's
   `SecureHelper:WrapFunction` wrappers are removed (they refuse AddOn callers).
5. The `PATCHES` list: exact-text hand changes, each with its reason, re-applied on every regeneration (e.g. no Edit
   Mode registration, combat deferrals, Retail frame names, and `VUIGP_KEYS_IN_SORT_ORDER`, Forever's footer order
   exported for `Glue/Prompts.lua`).

Everything else the port needs (button presses through secure bindings, combat-safe resizing, the
`VUIGP_InputUtil` switch, the Edit Mode focus effects) lives in our own files next to `Blizzard/`, never inside it.
