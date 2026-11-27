PUT {{base_url}}/v1/publications/{{journey_second}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-second-draft
{
  "title": "Finance snapshot"
}
HTTP 200

PUT {{base_url}}/v1/publications/{{journey_third}}
Authorization: Bearer {{owner_token}}
Idempotency-Key: {{journey_key}}-third-draft
{
  "title": "Research notes"
}
HTTP 200

GET {{base_url}}/v1/publications?first=2
Authorization: Bearer {{owner_token}}
HTTP 200
[Captures]
next_publication: jsonpath "$.pageInfo.endCursor"
[Asserts]
jsonpath "$.edges" count == 2
jsonpath "$.pageInfo.hasNextPage" == true
jsonpath "$.edges[*].node.publication" contains "{{journey_second}}"
jsonpath "$.edges[*].node.publication" contains "{{journey_third}}"

GET {{base_url}}/v1/publications?first=2&after={{next_publication}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges" count == 1
jsonpath "$.edges[0].node.publication" == "{{journey_publication}}"
jsonpath "$.pageInfo.hasNextPage" == false

GET {{base_url}}/v1/publications?q=Finance
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges" count == 1
jsonpath "$.edges[0].node.publication" == "{{journey_second}}"

GET {{base_url}}/v1/publications?relation=owned
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.edges" count == 3

GET {{base_url}}/v1/publications/{{journey_publication}}
Authorization: Bearer {{owner_token}}
HTTP 200
[Asserts]
jsonpath "$.capabilities" contains "manage"
jsonpath "$.capabilities" contains "erase"
jsonpath "$.capabilities" contains "share_external"
