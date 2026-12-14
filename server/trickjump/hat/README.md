# Party hat (models/kaytos_partyhat.mdl)

Original paper party crown, 9 skins in this order (the plugin uses the same order):
red, yellow, green, blue, purple, white, black, rainbow, gold.

- `makehat.py` reads a CS player model (cstrike/models/player/gign/gign.mdl) for the skeleton and head size,
  writes the textures (.bmp), `hat.smd`, `idle.smd` and `partyhat.qc`.
- Compile with Valve's studiomdl from the Half-Life SDK (built 32-bit on Linux: `gcc -m32`).
- The mesh is on the "Bip01 Head" bone; the plugin attaches the hat with MOVETYPE_FOLLOW + aiment,
  so the engine copies the player's head bone and the hat moves with the head.
- `render.py` draws the hat on the player model to check the fit.
