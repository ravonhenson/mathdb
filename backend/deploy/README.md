# Deploying the backend (AWS, us-east-2, account 042906007357)

AWS **Lambda** with a **Function URL**: HTTPS built in, no load balancer, billed per
request. The container image runs the same FastAPI app; the AWS Lambda Web Adapter
(copied into the image, see `../Dockerfile`) turns invocations into HTTP requests.

**Endpoint:** `https://wu6pypxohj3wjxpg7xhd4jc6qe0kwxgv.lambda-url.us-east-2.on.aws`
(`/readyz`, `/v1/latex`). The app reads it from `MyApp/MathServer.plist` (git-ignored).

## What's there

| Resource | Name |
|---|---|
| ECR repository | `mathdb-backend` (scan on push, keeps the last 10 images) |
| Lambda | `mathdb-api`: arm64 image, 1 GB, 60 s timeout, Function URL (auth NONE; the app checks `X-API-Key`) |
| Secrets | `mathdb/api-keys` and `mathdb/gemini-api-key`: JSON lists, read at start by ARN (`MATHDB_API_KEYS_SECRET`, `MATHDB_GEMINI_API_KEY_SECRET`) |
| IAM | role `mathdb-api-lambda`: basic execution (logs) + inline `mathdb-read-secrets` (those two secrets only) |
| Logs | CloudWatch `/aws/lambda/mathdb-api` |

The account's Lambda limit is 10 concurrent runs, which also caps what a leaked app key
could spend. Cost: Lambda at this volume is about $0 a month; Gemini usage is a
fraction of a cent a read.

Cold start (after a while idle): about 4 s before the first read (10 s on the first
start after a deploy, while Lambda caches the image). Warm requests: 0.2 s plus Gemini.

## Release

```sh
backend/deploy/release.sh      # tests, build (linux/arm64), push, point the function at it
```

One-time setup on a Mac: `colima start`, `brew install docker-credential-helper-ecr`,
and in `~/.docker/config.json`:
`"credHelpers": {"042906007357.dkr.ecr.us-east-2.amazonaws.com": "ecr-login"}`.
Build with `--provenance=false`: Lambda doesn't take multi-manifest images.

## Rotate the API key

Put both keys in the secret (`["new", "old"]`), force new instances (update the function's
configuration, or release), ship the app with the new key, then drop the old one. A key
in the app can be pulled out of it; it keeps strangers out, not a determined user.

## Check reading on real pages

`tools/math_acceptance/`: `crops.swift` cuts math out of a PDF the way the app circles
it; `eval_recognizer.py` reads them with a model and records results and timings.
Every result must render in the app's KaTeX.

## Tear down

```sh
aws lambda delete-function-url-config --region us-east-2 --function-name mathdb-api
aws lambda delete-function --region us-east-2 --function-name mathdb-api
```

The repository, secrets, and role stay until deleted.
