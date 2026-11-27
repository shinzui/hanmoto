GET {{base_url}}/v1/publications/{{publication}}/roles/owner?first=1
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"

GET {{base_url}}/v1/publications/{{publication}}/roles/admin
Authorization: Bearer {{manager_token}}
HTTP 404
[Asserts]
jsonpath "$.code" == "publication_unavailable"

GET {{base_url}}/v1/publications/{{publication}}/roles/owner?first=1
Authorization: Bearer {{manager_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.role" == "owner"
jsonpath "$.pageInfo.hasNextPage" == false
