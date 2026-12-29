## Project Rules

- Do not modify the repository root `README.md`. If a change is strictly necessary, obtain the user's explicit permission before making it.

## Test

```
moon test --target all
```

## CLI E2E Test

### No Behavior Change

```
moon run --target wasm scripts/cli_test.mbtx && git diff --exit-code cli_test
```

### Expect Behavior Change

```
moon run --target wasm scripts/cli_test.mbtx
```

## Web E2E Test

### Moondiff Review

```
npm run test:review-web
```

### Browser Extension

```
npm run test:extension
```
