# AGENTS.md — SVG Icon Design System

## Purpose

This repository contains a custom SVG icon library for a modern Linux desktop shell built with Quickshell.

The icons must form a single, coherent visual language. Every icon should look like it belongs to the same icon family, even when created by different agents at different times.

The target aesthetic is inspired by modern Material-style system icons, but the icons must be original and should not simply copy an existing icon set.

The icons are intended primarily for desktop-shell UI elements such as:

* Wi-Fi and networking
* Bluetooth
* Audio and microphone
* Battery and power
* Brightness
* Notifications
* System settings
* Workspace/window controls
* Hardware status
* Keyboard and mouse
* Media controls
* System actions
* Applications and utilities where appropriate

---

# Core Visual Style

## Overall

Icons must be:

* Flat
* Solid
* Filled
* Minimal
* Rounded
* Geometric
* Clean
* Modern
* Visually balanced
* Easily recognizable at small sizes
* Suitable for a Linux desktop shell

Think "modern Material-style filled system icon", not "traditional pictogram".

The icon should communicate its meaning through its silhouette and internal negative space rather than through outlines or decorative details.

## Absolutely Avoid

Do NOT create icons that are:

* Outline icons
* Stroke-only icons
* Line-art icons
* Thin wireframe icons
* Sharp or aggressively angular
* Skeuomorphic
* 3D
* Glossy
* Gradient-based
* Textured
* Shadowed
* Beveled
* Excessively detailed
* Cartoon-like
* Hand-drawn
* Filled with unnecessary decoration

Do not use borders around otherwise filled shapes.

---

# Shape Language

## Rounded Geometry

Use rounded geometry throughout the icon set.

Prefer:

* Rounded corners
* Rounded ends
* Smooth curves
* Soft transitions
* Circular or near-circular geometry
* Organic geometric forms

Avoid unnecessarily sharp corners.

When a corner does not need to communicate a specific meaning, round it.

For example, prefer:

```text
rounded rectangle
```

over:

```text
sharp rectangle
```

and:

```text
smooth curved signal
```

over:

```text
angular polygon
```

The icons should feel soft without becoming excessively bubbly.

---

# Filled Shapes

The primary construction technique is filled SVG geometry.

Prefer:

```svg
<path fill="currentColor" ... />
```

and similar filled shapes.

Avoid using:

```svg
stroke="currentColor"
```

as the primary icon construction technique.

The icon should remain visually coherent if all strokes were removed.

Use negative space intentionally.

For example:

```text
████████
██    ██
██    ██
████████
```

is preferable to constructing the same shape using a thin outline.

---

# Discrete Components

Icons should use clearly separated visual components where appropriate.

Do not unnecessarily connect independent elements into a single continuous shape.

For example, a Wi-Fi icon should communicate individual signal levels as discrete shapes:

```text
        ●

      ███

    ███████

  ███████████
```

rather than a collection of connected outline arcs.

Similarly, icons containing:

* signal levels
* status indicators
* notification indicators
* battery segments
* audio levels
* connection states
* progress indicators

should use clearly distinguishable components.

The components should have enough negative space between them to remain visually readable.

---

# Negative Space

Negative space is an important part of the icon language.

Use negative space deliberately to:

* Separate components
* Improve recognition
* Prevent visual clutter
* Make small icons readable
* Preserve the silhouette

Do not fill every available area.

However, avoid extremely thin gaps that disappear when the icon is rendered at 16px.

As a general rule:

> If two components represent different conceptual elements, they should normally have visible separation.

---

# Icon Grid

Use a consistent:

```text
24 × 24
```

viewBox for the entire library unless there is a compelling reason otherwise.

Every icon should start with:

```svg
<svg
    xmlns="http://www.w3.org/2000/svg"
    viewBox="0 0 24 24"
>
```

The icon should be optically centered within the 24×24 canvas.

Do not blindly center based only on mathematical bounds. Consider the visual mass of the icon.

Reference measurement: the Wi-Fi fan artwork spans y 5.3–20.6 (ink center
~12.95, i.e. ~1px below canvas center) while Bluetooth spans y 4.5–19.5
(center exactly 12.0), which made Wi-Fi read as sitting low next to the other
tray icons. Fix applied 2026-10-06: every `wifi-*.svg` (except `ethernet.svg`,
whose ink 4.75–20 is already centered) wraps its artwork in
`<g transform="translate(0 -1)">` so the whole family shares ink bounds
y 4.3–19.6 and stays registered across signal states. When adding icons, match
the Bluetooth bounds (ink vertically centered on y=12) rather than the raw
Wi-Fi path coordinates.

---

# Safe Area

Keep the main icon geometry inside an approximate:

```text
2px – 22px
```

safe area.

Do not unnecessarily touch the edges of the 24×24 viewBox.

Icons may extend closer to the edges when required by their shape, but this should be intentional.

---

# Color

Icons must be monochrome.

Do not hardcode colors into the SVG.

Use:

```svg
fill="currentColor"
```

where supported by the rendering system.

Do not use:

```svg
fill="#ffffff"
fill="#000000"
```

or other fixed colors.

The Quickshell UI should control the actual icon color.

Icons must therefore work equally well with:

* Light themes
* Dark themes
* Accent colors
* Disabled colors
* Hover colors
* Active colors

---

# No Gradients

Do not use:

```svg
<linearGradient>
<radialGradient>
```

or similar effects.

Icons are flat.

---

# No Shadows

Do not use:

```svg
filter
```

for shadows, glow, blur, or similar effects.

The shell is responsible for visual effects.

---

# No Raster Images

Every icon must be pure vector SVG.

Do not embed:

* PNG
* JPEG
* WebP
* Base64 raster images
* Screenshots
* Generated bitmap content

---

# Visual Weight

Icons should have a moderately strong visual weight.

They must remain readable at:

```text
16px
20px
24px
```

The primary target is approximately 20–24px.

Do not create extremely delicate details that disappear at small sizes.

At the same time, do not make icons so heavy that their internal negative spaces disappear.

The desired appearance is:

```text
solid + clean + balanced
```

not:

```text
thin + delicate
```

and not:

```text
huge + chunky
```

---

# Complexity

Prefer the simplest recognizable representation.

Before adding a detail, ask:

> Does this detail improve recognition?

If not, remove it.

An icon should ideally be recognizable from its silhouette alone.

Do not add decorative details merely to make the SVG appear more sophisticated.

---

# State Variants

When an icon has multiple states, keep the base geometry consistent.

For example:

```text
battery-empty.svg
battery-quarter.svg
battery-half.svg
battery-three-quarter.svg
battery-full.svg
battery-charging.svg
battery-warning.svg
```

These should look like members of the same family.

Do not redesign the entire battery between states.

Similarly:

```text
volume-muted
volume-low
volume-medium
volume-high
```

should share the same fundamental speaker geometry.

---

# System Icon Examples

## Wi-Fi

The Wi-Fi family should use discrete filled signal elements.

Prefer:

```text
       ●

     ███

   ███████

 ███████████
```

with clear separation between conceptual signal components.

Avoid:

```text
       ╭────╮
    ╭──╯    ╰──╮
  ╭─╯          ╰─╮
```

because this creates an outline/stroke appearance.

The Wi-Fi icon should feel like a set of carefully shaped filled pieces rather than several thick strokes.

## Battery

Use a simple filled battery body with rounded geometry.

The battery should not look like an outlined rectangle.

Use filled geometry and negative space to represent charge states.

## Volume

Use a filled speaker silhouette.

Sound waves should be represented as discrete filled curved shapes rather than thin strokes.

## Bluetooth

Use a filled, rounded geometric representation.

Avoid thin line-art Bluetooth symbols.

## Settings

Use a filled, rounded gear.

Avoid extremely thin gear teeth.

The gear should have a soft, modern silhouette.

---

# SVG Quality Requirements

Every SVG must be clean and production-ready.

Avoid:

* Unnecessary groups
* Duplicate paths
* Hidden geometry
* Unused definitions
* Unused IDs
* Embedded styles
* Inline CSS
* Metadata bloat
* Editor-specific junk
* Excessive decimal precision

Prefer simple SVG markup.

For example:

```svg
<svg
    xmlns="http://www.w3.org/2000/svg"
    viewBox="0 0 24 24"
>
    <path
        fill="currentColor"
        d="..."
    />
</svg>
```

Do not add unnecessary XML metadata.

---

# Path Quality

Paths should be intentionally designed.

Avoid excessive numbers of points when a simpler curve can produce the same shape.

Prefer:

* `C`
* `S`
* `Q`
* `A`

where appropriate for smooth geometry.

Do not create jagged approximations of curves using many tiny line segments.

---

# Consistency Rules

Before creating a new icon, inspect existing icons in the repository.

Match:

* Visual weight
* Corner roundness
* Proportions
* Negative-space density
* Overall scale
* Shape softness
* Level of detail
* Filled-vs-negative-space balance

Do not create an icon in isolation.

The existing icon set is the source of truth for visual consistency.

---

# Naming

Use lowercase kebab-case filenames.

Examples:

```text
wifi.svg
wifi-off.svg
wifi-low.svg
wifi-medium.svg
wifi-high.svg

battery-empty.svg
battery-low.svg
battery-medium.svg
battery-high.svg
battery-full.svg
battery-charging.svg

volume-muted.svg
volume-low.svg
volume-medium.svg
volume-high.svg

bluetooth.svg
bluetooth-off.svg

brightness-low.svg
brightness-medium.svg
brightness-high.svg

power.svg
restart.svg
shutdown.svg
settings.svg
search.svg
notifications.svg
```

Avoid names such as:

```text
WifiIcon.svg
wifiIcon.svg
wifi_1.svg
icon_wifi.svg
```

---

# Accessibility and Recognition

Icons must communicate their meaning visually.

Do not rely on tiny details.

At 16px:

* Wi-Fi should still look like Wi-Fi.
* Battery should still look like a battery.
* Volume should still look like a speaker.
* Bluetooth should still be recognizable.
* Power should still look like a power button.

If an icon becomes ambiguous at 16px, simplify it.

---

# AI Agent Instructions

When asked to create an icon:

1. Inspect the existing icon library.
2. Read this `AGENTS.md`.
3. Identify the visual conventions used by nearby icons.
4. Design the icon concept before writing SVG geometry.
5. Construct it using filled shapes.
6. Use rounded geometry.
7. Use deliberate negative space.
8. Keep independent components visually discrete.
9. Use the 24×24 viewBox.
10. Use `currentColor`.
11. Avoid strokes and outlines.
12. Avoid gradients, shadows, and effects.
13. Check readability at 16px, 20px, and 24px.
14. Compare the icon visually with existing icons.
15. Simplify if unnecessary details exist.
16. Ensure the SVG contains only clean production-ready geometry.
17. Do NOT test or render SVGs yourself. The user tests every time and reports results.

Do not simply generate a generic icon from memory.

The goal is not merely:

> "an SVG that represents the requested object."

The goal is:

> "an SVG that represents the requested object while looking like a member of this icon family."

---

# Review Checklist

Before considering an icon finished, verify:

* [ ] 24×24 viewBox
* [ ] Filled geometry
* [ ] No outline/stroke-based design
* [ ] Rounded geometry
* [ ] Flat appearance
* [ ] No gradients
* [ ] No shadows
* [ ] No fixed colors
* [ ] Uses `currentColor`
* [ ] No raster content
* [ ] No unnecessary details
* [ ] Clear negative space
* [ ] Discrete conceptual components
* [ ] Readable at 16px
* [ ] Visually balanced at 20–24px
* [ ] Consistent with existing icons
* [ ] Clean SVG markup
* [ ] Correct kebab-case filename

---

# Design Principle

The most important rule:

> Simple, rounded, filled shapes with intentional negative space.

The icons should feel like a carefully designed modern desktop icon system, not like Nerd Font glyphs converted into SVGs.

When choosing between more detail and better visual clarity, always choose visual clarity.

