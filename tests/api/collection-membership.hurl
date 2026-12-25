PUT {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: new-group
{"title":"Membership fixture"}
HTTP 200

PUT {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: new-page
{"title":"Membership page"}
HTTP 200

PUT {{base_url}}/v1/publications/{{publication_id}}/collection
Authorization: Bearer {{person_token}}
Idempotency-Key: join
{"collection":"{{collection_id}}"}
HTTP 200
[Captures]
joined: body
[Asserts]
jsonpath "$.changed" == true

PUT {{base_url}}/v1/publications/{{publication_id}}/collection
Authorization: Bearer {{person_token}}
Idempotency-Key: join
{"collection":"{{collection_id}}"}
HTTP 200
[Asserts]
body == "{{joined}}"

GET {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.summary.collection.title" == "Membership fixture"

GET {{base_url}}/v1/publications?collection={{collection_id}}
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.publication" == "{{publication_id}}"

GET {{base_url}}/v1/publications/{{publication_id}}/collection/roles/owner?first=1
Authorization: Bearer {{person_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.role" == "owner"

GET {{base_url}}/v1/publications?collection=bad
Authorization: Bearer {{person_token}}
HTTP 400
[Asserts]
jsonpath "$.code" == "invalid_filter"
jsonpath "$.parameter" == "collection"

DELETE {{base_url}}/v1/publications/{{publication_id}}/collection
Authorization: Bearer {{person_token}}
Idempotency-Key: leave
HTTP 200
[Asserts]
jsonpath "$.changed" == true
jsonpath "$.collection" == null

DELETE {{base_url}}/v1/publications/{{publication_id}}/collection
Authorization: Bearer {{person_token}}
Idempotency-Key: leave-again
HTTP 200
[Asserts]
jsonpath "$.changed" == false

DELETE {{base_url}}/v1/publications/{{publication_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: erase
HTTP 200

DELETE {{base_url}}/v1/collections/{{collection_id}}
Authorization: Bearer {{person_token}}
Idempotency-Key: delete
HTTP 200
