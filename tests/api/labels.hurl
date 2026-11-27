GET {{base_url}}/v1/publications/{{publication}}/labels
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"

GET {{base_url}}/v1/publications/{{publication}}/labels?first=1
Authorization: Bearer {{manager_token}}
HTTP 200
[Asserts]
jsonpath "$.edges" exists
jsonpath "$.pageInfo" exists
