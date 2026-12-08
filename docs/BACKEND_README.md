# Backend changes for Auto Scope reports

1. Leave "Not Applicable" out of rating averages
2. Return the client's details with the report

## 1. Leave "Not Applicable" out of rating averages

**Endpoints:** `POST /api/checklists/inspections`, and anywhere else ratings are calculated.

### Problem

The frontend sends `rating: null` for "Not Applicable" items, but the API returns `rating: 0` and counts it in the averages. This lowers the section and overall ratings.

Report `VIR-2026-12-BEABF` has section averages of 4, 5, 5 and 0. The last section's only item is "Not Applicable":

| | Now | Expected |
|---|---|---|
| Item `rating` | `0` | `null` |
| Section `averageRating` | `0` | `null` |
| `overallRating` | `3.5` | `4.67` |

### Rules

1. Skip any item whose status is in `excludedFromAverage` from `GET /api/admin/rating-scale` (for example "Not Applicable" and "Not Checked"). Store its rating as `null`.
2. If every item in a section is skipped, set the section's `averageRating` to `null` and leave that section out of `overallRating`.
3. If every section is skipped, set `overallRating` to `null`.
4. Otherwise keep the current formula. From the reports we checked, `overallRating` is the mean of the section averages.

### Existing reports

Please recalculate existing inspections once, so old reports show the correct ratings too.

## 2. Return the client's details with the report

**Endpoint:** `GET /api/checklists/inspections/:id` (the public one used by shared report links)

### Problem

Shared report links must show the client's name, email and mobile number. This endpoint doesn't return them, and `GET /api/inspection-requests/:id` needs a login, which people opening a shared link don't have.

### Change

Find the inspection request whose `inspectionId` is this inspection, and add its customer (the request's `userId`) to the response as `data.inspection.client`:

```json
{
  "success": true,
  "data": {
    "inspection": {
      "_id": "6b12b10b4382273b533beabf",
      "client": {
        "name": "First Last",
        "email": "client@example.com",
        "phone": "+971500000000"
      }
    }
  }
}
```

- Return only these three fields, not the whole user.
- Look them up on every read, so existing reports and links work too.
- If no request or customer is found, set `client` to `null`.
- Include `client` only once the report is approved. This endpoint needs no login.

The frontend already reads this field, so no frontend change is needed.
