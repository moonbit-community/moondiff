import { readFileSync } from "node:fs";
import { expect, test } from "../../tests/browser-test.mjs";
import { anonymousApi, routeGithub } from "./api-routes.mjs";

const repository = "moonbitlang/core";
const pullURL = `https://github.com/${repository}/pull/5013`;
const commit = "fc31228e940a592db949648c9e7e525e285bc899";
const parent = "d8e54e1fe4eea73b68bd155167cf6b50a03353cb";
const title = "refactor(encoding/hex): warn that Malformed will become abstract";
const filename = "encoding/hex/decode.mbt";
const visibility = '#visibility(change_to="abstract")';
const before = readFileSync(new URL("./fixtures/hex_decode.before.mbt", import.meta.url), "utf8");
const beforeLines = before.split("\n");
const oldDocs = beforeLines.slice(17, 19);
const newDocs = [
  "/// Raised when the input has odd length or contains a character that is not",
  "/// a hexadecimal digit.",
];
const after = before.replace(oldDocs.join("\n"), [...newDocs, visibility].join("\n"));
const patch = [
  "@@ -15,8 +15,9 @@",
  ...beforeLines.slice(14, 17).map(line => ` ${line}`),
  ...oldDocs.map(line => `-${line}`),
  ...[...newDocs, visibility].map(line => `+${line}`),
  ...beforeLines.slice(19, 22).map(line => ` ${line}`),
].join("\n");

async function openMalformedCommit(page) {
  await page.route("https://**", route => route.abort("blockedbyclient"));
  await anonymousApi(page);
  await routeGithub(page, "api", route => {
    const { pathname } = new URL(route.request().url());
    let result;
    switch (pathname) {
      case `/repos/${repository}/pulls/5013`:
        result = {
          title, html_url: pullURL, additions: 18, deletions: 9, changed_files: 5, commits: 3,
          base: { sha: parent, repo: { full_name: repository } },
          head: { sha: "59aba62d1dbbb3fc5040c58f7371f807363db7f5", repo: { full_name: repository } },
        };
        break;
      case `/repos/${repository}/commits/${commit}`:
        // The commit response includes the file under test.
        result = {
          sha: commit, html_url: `https://github.com/${repository}/commit/${commit}`,
          commit: { message: title }, parents: [{ sha: parent }],
          stats: { additions: 3, deletions: 2, total: 5 },
          files: [{ filename, status: "modified", additions: 3, deletions: 2, changes: 5, patch }],
        };
        break;
      default:
        if (!pathname.endsWith("/comments")) return route.abort("blockedbyclient");
        result = [];
    }
    return route.fulfill({ contentType: "application/json", body: JSON.stringify(result) });
  });
  await routeGithub(page, "content", route => {
    const { pathname } = new URL(route.request().url());
    const sources = {
      [`/${repository}/${parent}/${filename}`]: before,
      [`/${repository}/${commit}/${filename}`]: after,
    };
    if (!(pathname in sources)) return route.abort("blockedbyclient");
    return route.fulfill({ contentType: "text/plain", body: sources[pathname] });
  });
  await page.goto(`/${repository}/pull/5013/commits/${commit}`);
}

for (const algorithm of ["Token", "Tree"]) {
  test(`${algorithm} keeps rewritten Malformed docs above #visibility in Split and Unified`, async ({ page }) => {
    await openMalformedCommit(page);
    await expect(page.getByRole("checkbox", { name: "Ignore comments", exact: true })).toBeChecked();
    const section = page.locator(".file-card .semantic-section");
    await expect(section.locator(".semantic-section-title")).toContainText("Matched");
    await page.getByRole("button", { name: algorithm, exact: true }).click();
    if (algorithm === "Tree") {
      await expect(section.locator(".hunk-header")).not.toHaveCount(0);
    } else {
      await expect(section.locator(".hunk-header")).toHaveCount(0);
    }

    for (const layout of ["Split", "Unified"]) {
      await page.getByRole("button", { name: layout, exact: true }).click();
      const table = section.locator(`table.${layout.toLowerCase()}`);
      await expect(table).toBeVisible();
      await expect(table.locator("td.del")).toHaveCount(0);
      await expect(table.locator("td.add")).toHaveText(`${layout === "Unified" ? "+" : ""}${visibility}`);
      const rows = await table.locator("tr").evaluateAll((rows, docs) =>
        rows.flatMap(row => {
          const old = row.querySelector("td.old-line-number")?.textContent.trim();
          const next = row.querySelector("td.new-line-number")?.textContent.trim();
          if (next === "20") return [{ old, next, attribute: true }];
          const comments = [...row.querySelectorAll("td.ctx.ignored")]
            .map(cell => cell.textContent.trim())
            .filter(text => docs.includes(text));
          return comments.length ? [{ old, next, comments }] : [];
        }), [...oldDocs, ...newDocs]);
      expect(rows).toEqual([
        ...(layout === "Split"
          ? oldDocs.map((text, i) => ({
            old: String(18 + i), next: String(18 + i), comments: [text, newDocs[i]],
          }))
          : oldDocs.flatMap((text, i) => [
            { old: String(18 + i), next: "", comments: [text] },
            { old: "", next: String(18 + i), comments: [newDocs[i]] },
          ])),
        { old: "", next: "20", attribute: true },
      ]);
    }
  });
}
