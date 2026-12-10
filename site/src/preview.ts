// Live prices in link previews (Discord, Reddit, ...): functions/item/_middleware.ts adds a line
// to an item page's description tags, for link-preview bots only. PURE.

import { moneyText } from "./money.ts";

// The houses a preview shows (Normal, the only ruleset on the site so far) and their names.
export const PREVIEW_HOUSES: readonly [string, string][] = [
    ["normal-alliance", "Alliance"], ["normal-horde", "Horde"], ["normal-blackwater", "Blackwater"],
];

const BOTS = /discordbot|twitterbot|facebookexternalhit|facebot|slackbot|slack-imgproxy|redditbot|telegrambot|linkedinbot|whatsapp|skypeuripreview|embedly|iframely|mastodon|bluesky|cardyb|vkshare|pinterest|google-pagerenderer|discourse|mattermost|zulip|microsoftpreview|teams/i;

// PURE. Is this a link-preview bot (the only visitors the preview line is for)?
export function isPreviewBot(userAgent: string): boolean {
    return BOTS.test(userAgent);
}

// PURE. "Auction house now: Alliance 1g 2s, Horde 98s (Normal, market price)." from the price
// server's answer; null when no house has it listed.
export function previewText(prices: readonly { house: string; market: number; quantity: number }[]): string | null {
    const parts = PREVIEW_HOUSES.flatMap(([key, label]) => {
        const p = prices.find((x) => x.house === key);
        return p && p.quantity > 0 && p.market > 0 ? [`${label} ${moneyText(p.market)}`] : [];
    });
    return parts.length ? `Auction house now: ${parts.join(", ")} (Normal, market price).` : null;
}
