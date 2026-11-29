---
name: Gather Botanical Precision
colors:
  surface: '#f5fbf6'
  surface-dim: '#d6dbd7'
  surface-bright: '#f5fbf6'
  surface-container-lowest: '#ffffff'
  surface-container-low: '#eff5f0'
  surface-container: '#e9efea'
  surface-container-high: '#e4eae5'
  surface-container-highest: '#dee4df'
  on-surface: '#171d1a'
  on-surface-variant: '#414844'
  inverse-surface: '#2c322f'
  inverse-on-surface: '#ecf2ed'
  outline: '#717974'
  outline-variant: '#c1c8c2'
  surface-tint: '#3e6654'
  primary: '#0a3526'
  on-primary: '#ffffff'
  primary-container: '#244c3b'
  on-primary-container: '#91bba6'
  inverse-primary: '#a5d0ba'
  secondary: '#516352'
  on-secondary: '#ffffff'
  secondary-container: '#d4e8d2'
  on-secondary-container: '#576958'
  tertiary: '#4a2500'
  on-tertiary: '#ffffff'
  tertiary-container: '#6b3700'
  on-tertiary-container: '#ff993b'
  error: '#ba1a1a'
  on-error: '#ffffff'
  error-container: '#ffdad6'
  on-error-container: '#93000a'
  primary-fixed: '#c0ecd5'
  primary-fixed-dim: '#a5d0ba'
  on-primary-fixed: '#002115'
  on-primary-fixed-variant: '#264e3d'
  secondary-fixed: '#d4e8d2'
  secondary-fixed-dim: '#b8ccb7'
  on-secondary-fixed: '#0f1f12'
  on-secondary-fixed-variant: '#3a4b3b'
  tertiary-fixed: '#ffdcc3'
  tertiary-fixed-dim: '#ffb77d'
  on-tertiary-fixed: '#2f1500'
  on-tertiary-fixed-variant: '#6e3900'
  background: '#f5fbf6'
  on-background: '#171d1a'
  surface-variant: '#dee4df'
typography:
  headline-xl:
    fontFamily: Manrope
    fontSize: 32px
    fontWeight: '700'
    lineHeight: 40px
    letterSpacing: -0.03em
  headline-lg:
    fontFamily: Manrope
    fontSize: 26px
    fontWeight: '700'
    lineHeight: 34px
    letterSpacing: -0.025em
  headline-md:
    fontFamily: Manrope
    fontSize: 20px
    fontWeight: '600'
    lineHeight: 28px
    letterSpacing: -0.02em
  headline-sm:
    fontFamily: Manrope
    fontSize: 18px
    fontWeight: '600'
    lineHeight: 24px
    letterSpacing: -0.015em
  body-lg:
    fontFamily: Manrope
    fontSize: 16px
    fontWeight: '400'
    lineHeight: 24px
    letterSpacing: -0.01em
  body-md:
    fontFamily: Manrope
    fontSize: 14px
    fontWeight: '400'
    lineHeight: 20px
    letterSpacing: -0.005em
  body-sm:
    fontFamily: Manrope
    fontSize: 13px
    fontWeight: '400'
    lineHeight: 18px
    letterSpacing: 0em
  label-lg:
    fontFamily: Manrope
    fontSize: 14px
    fontWeight: '600'
    lineHeight: 20px
    letterSpacing: -0.005em
  label-md:
    fontFamily: Manrope
    fontSize: 12px
    fontWeight: '600'
    lineHeight: 16px
    letterSpacing: 0.01em
  label-sm:
    fontFamily: Manrope
    fontSize: 11px
    fontWeight: '700'
    lineHeight: 14px
    letterSpacing: 0.03em
  mono-time:
    fontFamily: Manrope
    fontSize: 13px
    fontWeight: '500'
    lineHeight: 16px
    letterSpacing: -0.01em
rounded:
  sm: 0.25rem
  DEFAULT: 0.5rem
  md: 0.75rem
  lg: 1rem
  xl: 1.5rem
  full: 9999px
spacing:
  gutter: 1rem
  gutter-sm: 0.75rem
  margin: 1.25rem
  margin-sm: 1rem
  space-xs: 0.25rem
  space-sm: 0.5rem
  space-md: 1rem
  space-lg: 1.25rem
  space-xl: 1.75rem
---

## Brand & Style
The design system establishes a focused, premium coordination environment tailored for discerning groups, modern households, and executive collectives. The brand voice balances botanical calm with architectural precision—marrying the tactile warmth of luxury stationery with the uncompromising utility of modern craft software. 

The aesthetic is Modern Tactile Minimalism: surfaces feel physical and considered, interactions provide immediate clarity, and dense temporal information is parsed through disciplined typography rather than visual noise. The UI prioritizes cognitive composure over gamification, ensuring coordination feels calm, deliberate, and dependable.

## Colors
The palette is rooted in an organic editorial space, departing from generic tech blues in favor of deeply saturated forest tones and warm paper backdrops.

- **Primary (`#244C3B`)**: Forest Green anchors structural actions, primary navigation items, focused day selections, and definitive confirmation states.
- **Secondary (`#A8BBA7`)**: Sage Green acts as a tonal bridge for secondary fills, muted multi-user avatars, and non-blocking scheduling slots.
- **Warm Canvas (`#F8F8F4`)**: The global page background resembles natural unbleached cardstock, mitigating screen glare and establishing warmth.
- **Surfaces (`#FFFFFF`)**: Pure white cards elevate against the warm background to cleanly compartmentalize agenda streams, task bundles, and modular sheets.
- **Typography Primary (`#252B28`)**: Deep charcoal delivers high-contrast readability without the clinical sharpness of `#000000`.
- **Meta & Inactive (`#8A928D`)**: Muted slate-green for timestamps, secondary member roles, borders, and quiet icons.
- **Tonal Accent Fill (`#E8F0E9`)**: Soft wash green utilized behind pill badges, selected date headers, and focused input backgrounds.
- **System States**: Amber (`#D97706`) signals action required, pending handovers, or unresolved scheduling clashes; Coral (`#DC2626`) indicates urgent cancellations or unassigned critical responsibilities.

## Typography
Manrope is deployed systematically across all touchpoints. Its geometric base provides modern structure, while balanced apertures and subtle curve softness prevent calendar screens from feeling clinical.

- **Numerics & Time Tracking**: All agenda hours, schedule timelines, and counts must use tabular lining figures (`font-variant-numeric: tabular-nums`) to maintain vertical scanning alignment across calendar columns and list views.
- **Tracking Discipline**: Display titles feature tight negative letter-spacing for editorial presence; metadata tags and pill labels feature slight positive tracking to ensure absolute clarity at micro sizes (11px–12px).
- **Hierarchy Mapping**: Headlines are strictly reserved for screen titles and grouping date markers. Body text handles user descriptions and agenda details. Labels dictate interactive chips, member ownership badges, and tab destinations.

## Layout & Spacing
The layout model is tailored for mobile portrait execution, prioritizing single-thumb ergonomics and vertical calendar scanning.

- **Vertical Grid Rhythm**: An 8pt spatial grid anchors the stack. Tight internal groupings (such as avatar + member name or time badge + calendar title) use `space-xs` (4px) and `space-sm` (8px). Structural stacking between distinct agenda blocks relies on `space-md` (16px) or `space-lg` (20px).
- **Canvas Margins**: Outer phone margins sit at `1.25rem` (20px) to maximize screen area while preventing accidental edge triggers. Within compact bottom sheets and modal overlays, margins drop to `1rem` (16px).
- **Thumb Zones**: All mission-critical interactive controls—view switches (Day, Week, Month), floating creation triggers, and navigation tabs—are docked within the lower 35% of the mobile viewport.
- **Scroll Enclosures**: Main feed items sit within safe scroll containers that account for a standard `84px` clearance buffer above the floating bottom navigation bar.

## Elevation & Depth
Depth is produced via subtle layering, perimeter hairpins, and diffused lighting rather than harsh drop shadows.

- **Border Architecture**: Every surface card, bottom sheet, and input frame uses an explicit `1px solid rgba(37, 43, 40, 0.08)` border. This establishes structural definition against the `#F8F8F4` warm ivory background without feeling stark.
- **Surface Elevation (Cards & Blocks)**: Static agenda cards rest at the base elevation, using pure white fills with a low-intensity ambient cast: `0px 2px 8px rgba(36, 76, 59, 0.04)`.
- **Floating Modals & Sheets**: Context menus, drag-and-drop agenda pickers, and expandable event drawers use an elevated shadow recipe: `0px 12px 32px rgba(37, 43, 40, 0.08), 0px 2px 6px rgba(37, 43, 40, 0.03)`.
- **Backdrop Blurs**: Floating headers and the bottom navigation bar use translucent surfaces (`rgba(248, 248, 244, 0.85)`) coupled with a `backdrop-filter: blur(12px)` effect, creating a sense of layered continuity as events slide beneath.

## Shapes
A roundedness level of `2` provides a polished, modern form factor that balances structural discipline with approachability.

- **Surface Cards & Day Cells**: Standard event cards, list modules, and bottom sheet containers utilize `1.25rem` (20px) border-radius (`rounded-xl` mapping) to soften information-dense views.
- **Action Elements & Inputs**: Text fields, segmented controls, and secondary buttons carry `0.75rem` (12px) to `1rem` (16px) curvature.
- **Micro Tokens & Status Pills**: Accountability badges ('Confirmed', 'Responsible', 'Pending Handover', 'Awaiting Action') and floating time markers use a complete circular pill profile (`border-radius: 9999px`) to immediately distinguish system status markers from clickable card surfaces.

## Components

### Buttons
- **Primary**: Solid Forest Green (`#244C3B`) fill, pure white label, `0.75rem` border radius, minimum height of `48px` to guarantee touch comfort. Pressed state scales smoothly to `0.98` with a deepened overlay of `rgba(0, 0, 0, 0.1)`.
- **Secondary**: Soft Green fill (`#E8F0E9`), Forest Green text (`#244C3B`), no outer border.
- **Tertiary / Ghost**: Transparent fill, Charcoal (`#252B28`) text, highlighted with a temporary `rgba(36, 76, 59, 0.05)` fill on active press.

### Accountability & Status Chips
- Pills utilize the circular pill silhouette (`9999px`), `11px` uppercase or `12px` medium label font, and inline micro-icons.
- **'Confirmed'**: Background `#E8F0E9`, Text `#244C3B`.
- **'Responsible' / Assigned**: Background `#244C3B`, Text `#FFFFFF` with a mini profile avatar nested at the leading edge.
- **'Pending Handover' / 'Awaiting Action'**: Background `#FEF3C7`, Text `#B45309`, Border `1px solid rgba(217, 119, 6, 0.2)`.
- **'Urgent Attention'**: Background `#FEE2E2`, Text `#DC2626`, Border `1px solid rgba(220, 38, 38, 0.2)`.

### Event & Calendar Cards
- Background is `#FFFFFF` with `1px solid rgba(37, 43, 40, 0.08)` border.
- Features a designated left-edge coordination rail: a 3px vertical accent indicator representing group/calendar category (e.g., Household, Work, Social).
- Interior layout incorporates time range (`mono-time`), primary event title (`headline-sm`), participant avatar cluster (`24px` overlapping rings with `2px` white borders), and accountability pill right-aligned.

### Input Fields
- Enclosed rectangular inputs with a `48px` touch target, `#FFFFFF` background, and `1px solid rgba(37, 43, 40, 0.12)` border.
- On focus, border transitions to `#244C3B` with an ambient glow: `0px 0px 0px 3px rgba(36, 76, 59, 0.12)`.
- Placeholder text utilizes `#8A928D`.

### Checkboxes & Responsibility Toggles
- Square checks with `6px` corner radius.
- Unchecked: `#FFFFFF` fill with `1.5px solid #8A928D`.
- Checked: `#244C3B` solid fill with a crisp white check icon; when a handover task is completed, an animated strikethrough affects the associated title.

### Bottom Navigation Bar
- Docked, floating structure with `20px` margins from the screen edge and `12px` clearance above the home indicator.
- Glassmorphic Warm Ivory background (`rgba(248, 248, 244, 0.9)`), `24px` rounded borders, and subtle top hairline border.
- Active items are highlighted via a Forest Green icon and micro-dot indicator; inactive items sit at `#8A928D`. Center button features an elevated `52px` circular quick-add action trigger in primary `#244C3B`.