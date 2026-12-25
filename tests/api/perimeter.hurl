GET {{base_url}}/v1/collections
HTTP 401
[Asserts]
jsonpath "$.code" == "invalid_credentials"

GET {{base_url}}/v1/collections/suggestions
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"
jsonpath "$.code" == "invalid_credentials"

GET {{base_url}}/v1/collections?first=500
HTTP 400
[Asserts]
jsonpath "$.code" == "page_size_too_large"

GET {{base_url}}/v1/publications
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"
header "WWW-Authenticate" contains "Bearer"
jsonpath "$.code" == "invalid_credentials"
jsonpath "$.status" == 401
jsonpath "$.retryable" == false

GET {{base_url}}/v1/nope
HTTP 404
[Asserts]
jsonpath "$.code" == "not_found"

PUT {{base_url}}/v1/publications/pub_01perimeter
Authorization: Bearer perimeter-fixture
Content-Type: application/json
```
{
```
HTTP 400
[Asserts]
jsonpath "$.code" == "body_parse_error"

PATCH {{base_url}}/v1/publications
HTTP 405
[Asserts]
header "Allow" == "GET, HEAD"
jsonpath "$.code" == "method_not_allowed"

OPTIONS {{base_url}}/v1/publications
Origin: {{ui_origin}}
Access-Control-Request-Method: GET
Access-Control-Request-Headers: authorization,idempotency-key
HTTP 204
[Asserts]
header "Access-Control-Allow-Origin" == "{{ui_origin}}"
header "Access-Control-Allow-Headers" contains "Idempotency-Key"

OPTIONS {{base_url}}/v1/publications
Origin: https://other.example
Access-Control-Request-Method: GET
HTTP 403
[Asserts]
jsonpath "$.code" == "cors_origin_denied"

GET {{base_url}}/v1/publications
Origin: {{ui_origin}}
HTTP 401
[Asserts]
header "Access-Control-Allow-Origin" == "{{ui_origin}}"


GET {{base_url}}/v1/publications?first=500
HTTP 400
[Asserts]
jsonpath "$.code" == "page_size_too_large"

GET {{base_url}}/v1/publications/pub_01perimeter/revisions
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"
jsonpath "$.code" == "invalid_credentials"

GET {{base_url}}/v1/session
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"
jsonpath "$.code" == "invalid_credentials"
