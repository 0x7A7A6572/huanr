---
name: "换日 HuanRi — Calm Recall"
description: "Lightweight, non-intrusive Android learning reminder design system built around soft cards, low-saturation teal accents, and zero-guilt active recall."
---

## Overview

**换日 (HuanRi)** is an Android learning-reminder app that turns the moment of opening an entertainment app into a calm, 3-second active recall pause—like receiving a clean "study receipt" rather than a system warning or advertisement.

The visual language is **Clean, Soft, Friendly, Minimal, Card-based, and Not Gamified**. Generous `#F7F7F7` breathing room, crisp `#FFFFFF` rounded cards (`16px`), and a low-saturation teal (`#4F8A8B` / `#276566`) establish focus without urgency. No red warning banners, no exclamation marks, no countdown pressure, and no promotional gradients.

## Colors

The palette pairs a calm, low-saturation teal (`#4F8A8B` brand accent, `#276566` accessible interactive primary) with neutral paper-like surfaces (`#F7F7F7` canvas background, `#FFFFFF` elevated cards, `#F5F5F5` borderless inputs) and soft charcoal typography (`#2D2D2D` primary, `#8A8A8A` secondary).

- **Brand Teal (`brand-teal`):** `#4F8A8B` — Used for decorative accents, selected icon rings, progress bars, and soft highlights.
- **Primary (`light.primary`):** `#276566` — Accessible deep teal for filled primary buttons and active states paired with `#FFFFFF` text.
- **Surfaces:** `#F7F7F7` page background, `#FFFFFF` cards, `#F5F5F5` input fields, and `#E8F1F1` soft teal-tinted pill containers.
- **Forbidden:** Red warning bars, harsh alert hues, or decorative gradients.

```yaml
colors:
  brand-teal: "#4F8A8B"
  brand-teal-soft: "#E8F1F1"
  muted-text: "#666666"
  success: "#1F6346"
  success-soft: "#E7F4EE"
  light:
    primary: "#276566"
    on-primary: "#FFFFFF"
    primary-container: "#E8F1F1"
    on-primary-container: "#1B4B4C"
    secondary: "#4D6262"
    on-secondary: "#FFFFFF"
    secondary-container: "#ECEFEF"
    on-secondary-container: "#3F4848"
    surface: "#F7F7F7"
    on-surface: "#2D2D2D"
    surface-container-lowest: "#FFFFFF"
    surface-container-low: "#F5F5F5"
    surface-container: "#EFEFEF"
    surface-variant: "#E6EAEA"
    on-surface-variant: "#5C5F5F"
    outline: "#8A8A8A"
    outline-variant: "#E2E5E5"
    scrim: "#000000"
  dark:
    primary: "#95D1D2"
    on-primary: "#003738"
    primary-container: "#276566"
    on-primary-container: "#E8F1F1"
    secondary: "#B4CBCB"
    on-secondary: "#1F3434"
    secondary-container: "#2E3535"
    on-secondary-container: "#CFE7E7"
    surface: "#141717"
    on-surface: "#E6E8E8"
    surface-container-lowest: "#1C2020"
    surface-container-low: "#222626"
    surface-container: "#282D2D"
    surface-variant: "#323838"
    on-surface-variant: "#A9B0B0"
    outline: "#707979"
    outline-variant: "#323838"
    scrim: "#000000"
```

## Typography

Clean system sans-serif typography using **Roboto** (with Noto Sans SC fallback for CJK legibility). Hierarchy relies on weight and subtle size steps rather than oversized display text: page titles are `20px`–`22px` semi-bold, section/card titles are `18px` semi-bold, body copy is `14px`, and metadata/labels are `12px`. Flashcard prompts in the floating reminder use `24px` semi-bold for instant 3-second scannability.

```yaml
typography:
  display-card:
    fontFamily: "Roboto"
    fontSize: 24px
    fontWeight: 600
    lineHeight: 32px
    letterSpacing: -0.2px
  page-title:
    fontFamily: "Roboto"
    fontSize: 22px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: -0.2px
  headline-sm:
    fontFamily: "Roboto"
    fontSize: 18px
    fontWeight: 600
    lineHeight: 26px
    letterSpacing: 0px
  title-md:
    fontFamily: "Roboto"
    fontSize: 16px
    fontWeight: 600
    lineHeight: 24px
    letterSpacing: 0px
  title-sm:
    fontFamily: "Roboto"
    fontSize: 14px
    fontWeight: 600
    lineHeight: 20px
    letterSpacing: 0px
  body-md:
    fontFamily: "Roboto"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 21px
    letterSpacing: 0px
  label-md:
    fontFamily: "Roboto"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 16px
    letterSpacing: 0.1px
  body-sm:
    fontFamily: "Roboto"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 18px
    letterSpacing: 0px
```

## Layout & Spacing

Designed for Android portrait (`360×800` logical px / `390px` mobile frame). Uses a single-column **Fluid Grid** with `16px` horizontal page margins, `16px` internal card padding, and `12px`–`16px` vertical gaps between cards and form groups. Bottom navigation bar (`64px` height) anchors the three root tabs (`规则`, `卡片库`, `我的`).

```yaml
spacing:
  xs: 4px
  sm: 8px
  md: 12px
  lg: 16px
  xl: 20px
  2xl: 24px
  3xl: 32px
```

## Elevation & Depth

Surfaces separate primarily through tonal contrast (`#FFFFFF` cards resting on `#F7F7F7` background) paired with an ultra-light ambient shadow (`0 4px 12px rgba(0, 0, 0, 0.06)`) on standard cards, and a slightly deeper floating shadow (`0 8px 24px rgba(0, 0, 0, 0.12)`) on the overlay study reminder card. Avoid heavy borders or drop shadows.

## Shapes

Generous, friendly rounded corners throughout: `16px` for content cards, `20px` for the floating reminder card, `12px` for buttons, inputs, and app icons, and `9999px` (full pill) for status tags and floating action buttons.

```yaml
rounded:
  sm: 8px
  md: 12px
  lg: 16px
  xl: 20px
  full: 9999px
```

## Motion & Micro-interaction

Motion is gentle, unhurried, and never gamified. Taps respond crisply in `120ms`, card flips use a clean `220ms` ease-out transition, and the floating reminder card enters with a soft `250ms` deceleration. Auto-close mode uses a calm `2px` linear progress bar shrinking right-to-left without pulsing or urgent ticks.

```yaml
motion:
  tap-feedback:
    duration: 120ms
    delay: 0ms
    timingFunction: ease-out
  card-flip:
    duration: 220ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
  overlay-enter:
    duration: 250ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
```

## Voice & Content Strategy

- **Tone:** Calm, encouraging, matter-of-fact, zero-guilt. Never scold the user for opening an entertainment app.
- **Action Labels:** Clear, concise Chinese verb phrases (`新建规则`, `保存规则`, `查看答案`, `记住了`, `没记住`, `跳过`).
- **Metadata & Counts:** Use `tabular-nums` and middle-dot separators (`随机抽取卡片库 · 今日已触发 3 次`, `共 24 张 · 今日已复习 8 张`).
- **Icons:** Linear icons with `2px` stroke and rounded caps (Material Symbols Outlined at weight `300`/`400` or clean `2px` stroke inline SVGs).

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **Chip** → `@components/chip.html` — `chip-action`, `chip-input`, `chip-with-icon`
- **Input Field** → `@components/input-field.html` — `input-field-text`, `input-field-icon`
- **Tabs** → `@components/tabs.html` — `tabs-horizontal`, `tabs-with-icon`
