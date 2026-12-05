// Roblox font family (file name under rbxasset://fonts/families/<Name>.json) ->
// local stand-in font (CSS family + @fontsource package). Shared by the renderer,
// the harness and the calibration script.
export const FONTS = {
  FredokaOne: { css: 'Fredoka One', pkg: 'fredoka-one' },
  Nunito: { css: 'Nunito', pkg: 'nunito' },
  Montserrat: { css: 'Montserrat', pkg: 'montserrat' },
  GothamSSm: { css: 'Montserrat', pkg: 'montserrat' }, // Gotham is proprietary; Montserrat is the usual stand-in
  BuilderSans: { css: 'Inter', pkg: 'inter' }, // closest freely bundled grotesque
  BuilderExtended: { css: 'Montserrat', pkg: 'montserrat' },
  LuckiestGuy: { css: 'Luckiest Guy', pkg: 'luckiest-guy' },
  Bangers: { css: 'Bangers', pkg: 'bangers' },
  SourceSansPro: { css: 'Source Sans 3', pkg: 'source-sans-3' },
  Roboto: { css: 'Roboto', pkg: 'roboto' },
  Arial: { css: 'Arimo', pkg: 'arimo' },
  Arimo: { css: 'Arimo', pkg: 'arimo' },
  LegacyArial: { css: 'Arimo', pkg: 'arimo' }, // Enum.Font.Legacy, the Instance.new default
  Ubuntu: { css: 'Ubuntu', pkg: 'ubuntu' },
  TitilliumWeb: { css: 'Titillium Web', pkg: 'titillium-web' },
  Oswald: { css: 'Oswald', pkg: 'oswald' },
  PermanentMarker: { css: 'Permanent Marker', pkg: 'permanent-marker' },
  ComicNeueAngular: { css: 'Comic Neue', pkg: 'comic-neue' },
  PatrickHand: { css: 'Patrick Hand', pkg: 'patrick-hand' },
  PressStart2P: { css: 'Press Start 2P', pkg: 'press-start-2p' },
};
export const DEFAULT_ROBLOX_FAMILY = 'SourceSansPro';

export function robloxFamilyName(family) {
  return (
    String(family || '')
      .replace(/^.*\//, '')
      .replace(/\.json$/, '') || DEFAULT_ROBLOX_FAMILY
  );
}

// The headless engine (Luau Execution) lays out every GuiObject with Source Sans
// Pro regardless of FontFace [engine]: Regular below 600, Bold from 600 up, and
// Semibold only for SourceSansPro 600 itself.
export function headlessFont(roblox, weight) {
  let w = weight >= 600 ? 700 : 400;
  if (roblox === 'SourceSansPro') w = weight >= 700 ? 700 : weight >= 600 ? 600 : weight <= 300 ? 300 : 400;
  return { roblox: 'SourceSansPro', family: FONTS.SourceSansPro.css, weight: w };
}
