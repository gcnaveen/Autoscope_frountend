# Dates and times shown in Auto Scope

Every date or time the app shows, where it appears, and which field of the API response it comes from. Dates are shown in the viewer's device time zone.

## Customer

| Page | Shown as | Backend key | Endpoint | Format |
|---|---|---|---|---|
| Customer dashboard | Date on each request card | `createdAt` | `GET /inspection-requests/me` | 6 Dec 2026 |
| Request details | "Preferred:" chip, **Preferred Date** | `preferredDate` | `GET /inspection-requests/:id` | 6 Dec 2026 |
| Request details | "Time:" chip, **Preferred Time** | `preferredTime` | same | As saved, e.g. 10:00 AM |
| Request details | **Created** | `createdAt` | same | 6 Dec 2026, 5:30 PM |
| Request details | **Updated** | `updatedAt` | same | 6 Dec 2026, 5:30 PM |
| Request form | **Preferred Date**, **Preferred Time** (entered by the customer) | Sent as `preferredDate`, `preferredTime` | `POST` request | Entered, not read back |

## Inspector

| Page | Shown as | Backend key | Endpoint | Format |
|---|---|---|---|---|
| Inspector dashboard | "Preferred:" line on each job | `preferredDate` + `preferredTime` | `GET /inspection-requests/inspector/assigned` | 6 Dec 2026 10:00 AM |
| Inspector dashboard | Date line when there's no preferred date | `inspectionDate`, else `scheduledAt`, else `createdAt` | same | 6 Dec 2026, 5:30 PM |
| Inspector dashboard | **Report date range** filter (not shown, used to filter) | `inspectionEndTime`, else `inspectionDate`, else `createdAt` | same | – |
| Request details | **Preferred Date** | `preferredDate` | `GET /inspection-requests/:id` | 6 Dec 2026 |
| Request details | **Preferred Time** | `preferredTime` | same | As saved |
| Start inspection form | **Last Service Date** (picked by inspector) | `vehicleDetails.lastServiceDate` | Saved with the inspection | Text, e.g. 2026-05-01 |
| Start inspection form | **Warranty Ends In** (picked by inspector) | `vehicleDetails.warrantyEndsIn` | Saved with the inspection | Text, e.g. APR-27 |

## Admin

| Page | Shown as | Backend key | Endpoint | Format |
|---|---|---|---|---|
| Admin dashboard | Today's date under the greeting | None (device clock) | – | Saturday, 12 Dec 2026 |
| Inspection Requests | **Assigned At** | `assignedAt` | Admin request list | 06 Dec 2026 • 5:30 PM |
| Inspection Requests | **Updated** | `updatedAt` | same | 06 Dec 2026 • 5:30 PM |
| Inspection Requests | **Preferred** | `preferredDate` + `preferredTime` | same | 06 Dec 2026 • 10:00 AM |
| Manage Reviews | **Created** | `createdAt` (or `created_at`) | Reviews list | 6 Dec 2026, 5:30 PM |

The Users and Inspectors pages show no dates.

## Inspection report (web page and PDF)

From `GET /checklists/inspections/:id` (under `data.inspection`), except **Requested At**, which comes from the customer request.

| Shown as | Backend key | Format |
|---|---|---|
| **Inspection ID** (VIR-yyyy-mm-xxxxx): year and month | `inspectionDate` | – |
| **Requested At** | Request `createdAt` (`GET /inspection-requests/:id`). Only when opened from a dashboard; hidden on shared links, which have no request. | 2026-12-04 17:54 |
| **Inspection Completed At** | `completedAt` | 2026-12-04 17:54 |
| **Approved At** | `adminApprovedAt`. Hidden until approved. | 2026-12-04 18:19 |
| **Last Service Date** | `vehicleDetails.lastServiceDate` | As saved, e.g. 2026-05-01 |
| **Warranty Ends In** | `vehicleDetails.warrantyEndsIn` | As saved, e.g. APR-27 |

## Used for sorting only

Not shown on their own, but the new **Sort** menus use them:

- Inspector dashboard and Inspection Requests: `createdAt` (Newest/Oldest first), `preferredDate` (Preferred date), `updatedAt` (Recently updated).
- Customer dashboard: `createdAt`.

## Known issue: Inspection Date is off by the time-zone difference

When an inspection is submitted, the app sends `inspectionDate` as the phone's local time without a time zone (for example `2026-12-04T17:54:00` instead of `2026-12-04T13:54:00Z`). The server reads it as UTC, so the report shows it 4 hours late in the UAE (21:54 instead of 17:54). The other dates are correct. The fix is one line in `start_inspection_page.dart` and applies to new inspections only.
