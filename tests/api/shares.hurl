GET {{base_url}}/v1/publications/{{publication}}/shares
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"

GET {{base_url}}/v1/publications/{{publication}}/shares?status=bogus
Authorization: Bearer {{manager_token}}
HTTP 400
[Asserts]
jsonpath "$.code" == "invalid_filter"
jsonpath "$.parameter" == "status"

GET {{base_url}}/v1/publications/{{publication}}/shares?first=1
Authorization: Bearer {{manager_token}}
HTTP 200
[Asserts]
jsonpath "$.edges" exists
jsonpath "$.pageInfo" exists
jsonpath "$..token" not exists
jsonpath "$..digest" not exists
jsonpath "$..url" not exists
