GET {{base_url}}/v1/publications/{{publication}}/activity
HTTP 401
[Asserts]
header "Content-Type" contains "application/problem+json"

GET {{base_url}}/v1/publications/{{publication}}/activity?after=garbage
Authorization: Bearer {{manager_token}}
HTTP 400
[Asserts]
jsonpath "$.code" == "invalid_cursor"

GET {{base_url}}/v1/publications/{{publication}}/activity?first=1
Authorization: Bearer {{manager_token}}
HTTP 200
[Captures]
first_activity: jsonpath "$.edges[0].node.activity"
cursor: jsonpath "$.pageInfo.endCursor"
[Asserts]
jsonpath "$.pageInfo.hasNextPage" == true

GET {{base_url}}/v1/publications/{{publication}}/activity?first=1&after={{cursor}}
Authorization: Bearer {{manager_token}}
HTTP 200
[Asserts]
jsonpath "$.edges[0].node.activity" != "{{first_activity}}"
