PUT {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-create
{
  "title": "Hurl fixture"
}
HTTP 200
[Captures]
create_result: body
[Asserts]
jsonpath "$.publication" == "{{publication_id}}"

GET {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.title" == "Hurl fixture"

PUT {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-create
{
  "title": "Hurl fixture"
}
HTTP 200
[Asserts]
body == "{{create_result}}"

PATCH {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-retitle
{
  "title": "Retitled Hurl fixture"
}
HTTP 200

GET {{base_url}}/v1/publications/{{publication_id}}/current
Authorization: Bearer {{person_token}}
HTTP 404
[Asserts]
jsonpath "$.code" == "publication_unavailable"

DELETE {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: hurl-erase
HTTP 200
