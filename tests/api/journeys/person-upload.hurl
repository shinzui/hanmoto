GET {{base_url}}/v1/session
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.subject" == "{{owner_subject}}"
jsonpath "$.kind" == "person"
jsonpath "$.capabilities" contains "create_publication"

PUT {{base_url}}/v1/publications/{{journey_publication}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-create
{
  "title": "Interface journey report"
}
HTTP 200
[Captures]
created: body

PUT {{base_url}}/v1/publications/{{journey_publication}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-create
{
  "title": "Interface journey report"
}
HTTP 200
[Asserts]
body == "{{created}}"

POST {{base_url}}/v1/publications/{{journey_publication}}/uploads
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-first
Content-Type: application/json
```
{
  "entryPath": "index.html",
  "files": [
    {"path": "index.html", "sha256": "{{html_digest}}", "size": {{html_size}}, "mediaType": "text/html"},
    {"path": "style.css", "sha256": "{{css_digest}}", "size": {{css_size}}, "mediaType": "text/css"}
  ]
}
```
HTTP 200
[Captures]
upload: jsonpath "$.uploadId"
[Asserts]
jsonpath "$.missing" contains "{{html_digest}}"
jsonpath "$.missing" contains "{{css_digest}}"

PUT {{base_url}}/v1/publications/{{journey_publication}}/uploads/{{upload}}/{{html_digest}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-first
Content-Type: application/octet-stream
file,tests/api/journeys/fixtures/index.html;
HTTP 200
[Asserts]
jsonpath "$.staged" == true

PUT {{base_url}}/v1/publications/{{journey_publication}}/uploads/{{upload}}/{{css_digest}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-first
Content-Type: application/octet-stream
file,tests/api/journeys/fixtures/style.css;
HTTP 200
[Asserts]
jsonpath "$.staged" == true

POST {{base_url}}/v1/publications/{{journey_publication}}/publish
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-first
{
  "uploadId": "{{upload}}",
  "setCurrent": true
}
HTTP 200
[Captures]
first_revision: jsonpath "$.revision"
[Asserts]
jsonpath "$.sequence" == 1
jsonpath "$.viewerUrl" exists
