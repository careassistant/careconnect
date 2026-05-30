# Staff CRUD Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a full CRUD UI for `Provider::Profile` (staff) and nested `Calendar::WorkingHour` management, served through Rails JSON API endpoints consumed by a React SPA.

**Architecture:** Rails API controllers under `Api::StaffController` and `Api::Staff::WorkingHoursController` (both tenant-scoped via `Api::BaseController`). React pages at `/staff`, `/staff/new`, `/staff/:id/edit`, and `/staff/:id/working-hours` using React Query for data fetching and Catalyst UI components for rendering.

**Tech Stack:** Ruby on Rails (JSON API), React + TypeScript, React Router v6, @tanstack/react-query, Catalyst UI components (Tailwind-based), Nameable gem (name parsing), FullAddress concern (address parsing).

---

## File Map

**Create:**
- `app/domains/provider/models/profile.rb` — add `status` enum
- `app/controllers/api/staff_controller.rb`
- `app/controllers/api/staff/working_hours_controller.rb`
- `spec/requests/api/staff_spec.rb`
- `spec/requests/api/staff/working_hours_spec.rb`
- `app/frontend/features/Staff/useStaff.ts`
- `app/frontend/features/Staff/StaffList.tsx`
- `app/frontend/features/Staff/StaffForm.tsx`
- `app/frontend/features/Staff/WorkingHours/useWorkingHours.ts`
- `app/frontend/features/Staff/WorkingHours/WorkingHourList.tsx`
- `app/frontend/features/Staff/WorkingHours/WorkingHourForm.tsx`
- `app/frontend/pages/StaffPage.tsx`
- `app/frontend/pages/StaffFormPage.tsx`
- `app/frontend/pages/WorkingHoursPage.tsx`

**Modify:**
- `config/routes/api.rb` — add staff + working_hours routes
- `app/frontend/App.tsx` — add `/staff/*` routes

---

## Task 1: Add status enum to Provider::Profile + API routes

**Files:**
- Modify: `app/domains/provider/models/profile.rb`
- Modify: `config/routes/api.rb`

- [ ] **Step 1: Add status enum to Provider::Profile**

Open `app/domains/provider/models/profile.rb`. Add this enum after the existing `audited` line:

```ruby
audited except: %i[embedding]

enum :status, {active: 0, inactive: 1}, prefix: true
```

- [ ] **Step 2: Add routes to api.rb**

Open `config/routes/api.rb`. Replace the file with:

```ruby
namespace :api do
  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:destroy], module: :orders
  end

  resources :invoices, only: [:index, :create, :show] do
    collection { get :summary }
  end

  resources :sessions, only: [] do
    collection { get :summary }
  end

  resources :staff, only: [:index, :show, :create, :update, :destroy] do
    resources :working_hours, only: [:index, :create, :update, :destroy],
      module: :staff
  end
end
```

- [ ] **Step 3: Verify routes load**

```bash
with-rvm bin/rails routes | grep staff
```

Expected output includes lines like:
```
         api_staff_index GET    /api/staff(.:format)
               api_staff GET    /api/staff/:id(.:format)
     api_staff_working_hours GET /api/staff/:staff_id/working_hours(.:format)
```

- [ ] **Step 4: Commit**

```bash
git add app/domains/provider/models/profile.rb config/routes/api.rb
git commit -m "feat: add provider status enum and staff API routes"
```

---

## Task 2: Api::StaffController

**Files:**
- Create: `app/controllers/api/staff_controller.rb`

- [ ] **Step 1: Create the controller**

```ruby
# frozen_string_literal: true

module Api
  class StaffController < Api::BaseController
    before_action :set_staff, only: [:show, :update, :destroy]

    def index
      scope = Provider::Profile.order(:name)
      scope = scope.search(params[:q]) if params[:q].present?
      render json: scope.map { |p| staff_summary(p) }
    end

    def show
      render json: staff_detail(@staff)
    end

    def create
      staff = Provider::Profile.new(profile_params)
      if staff.save
        upsert_contacts(staff)
        render json: staff_detail(staff), status: :created
      else
        render json: {errors: staff.errors.full_messages}, status: :unprocessable_entity
      end
    end

    def update
      if @staff.update(profile_params)
        upsert_contacts(@staff)
        render json: staff_detail(@staff)
      else
        render json: {errors: @staff.errors.full_messages}, status: :unprocessable_entity
      end
    end

    def destroy
      @staff.destroy!
      head :no_content
    end

    private

    def set_staff
      @staff = Provider::Profile.find(params[:id])
    rescue ActiveRecord::RecordNotFound
      render_error(:staff_not_found, :not_found)
    end

    def profile_params
      params.permit(:name, :status, :locale, :timezone, :commission_modifier)
    end

    def upsert_contacts(profile)
      upsert_contact(profile, "Contact::Email", :email, params[:email])
      upsert_contact(profile, "Contact::Number", :phone, params[:phone])
      upsert_address(profile, params[:address])
    end

    def upsert_contact(profile, type, scope_method, value)
      return if value.nil?

      contact = profile.contacts.send(:"#{scope_method}s").primary.first
      if value.blank?
        contact&.destroy
      elsif contact
        contact.update!(identity: value)
      else
        profile.contacts.create!(type: type, identity: value, primary: true)
      end
    end

    def upsert_address(profile, value)
      return if value.nil?

      contact = profile.contacts.addresses.primary.first
      if value.blank?
        contact&.destroy
      elsif contact
        contact.full_address = value
        contact.save!
      else
        addr = profile.contacts.build(type: "Contact::Address", primary: true)
        addr.full_address = value
        addr.save!
      end
    end

    def staff_summary(profile)
      {
        id: profile.id,
        code: profile.code,
        name: profile.name,
        status: profile.status
      }
    end

    def staff_detail(profile)
      {
        id: profile.id,
        code: profile.code,
        name: profile.name,
        status: profile.status,
        locale: profile.locale,
        timezone: profile.timezone,
        commission_modifier: profile.commission_modifier,
        email: profile.contacts.email&.identity,
        phone: profile.contacts.number&.identity,
        address: profile.contacts.address&.full_address
      }
    end
  end
end
```

- [ ] **Step 2: Commit**

```bash
git add app/controllers/api/staff_controller.rb
git commit -m "feat: add Api::StaffController"
```

---

## Task 3: Api::StaffController request specs

**Files:**
- Create: `spec/requests/api/staff_spec.rb`

- [ ] **Step 1: Write the spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::StaffController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/staff" do
    it "returns all staff ordered by name" do
      alice = create(:provider_profile, :without_default_working_hours, name: "Alice Doe")
      bob   = create(:provider_profile, :without_default_working_hours, name: "Bob Smith")

      get "/api/staff"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to eq(["Alice Doe", "Bob Smith"])
    end

    it "filters by q param" do
      create(:provider_profile, :without_default_working_hours, name: "Alice Doe")
      bob = create(:provider_profile, :without_default_working_hours, name: "Bob Smith")

      get "/api/staff", params: {q: "Bob"}

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to eq(["Bob Smith"])
    end

    it "includes id, code, name, status keys" do
      create(:provider_profile, :without_default_working_hours)

      get "/api/staff"

      expect(response.parsed_body.first).to include("id", "code", "name", "status")
    end
  end

  describe "GET /api/staff/:id" do
    let(:staff) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

    it "returns staff detail" do
      get "/api/staff/#{staff.id}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["name"]).to eq("Jane Doe")
      expect(body).to include("email", "phone", "address", "locale", "timezone", "commission_modifier")
    end

    it "returns 404 for unknown id" do
      get "/api/staff/0"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("staff_not_found")
    end
  end

  describe "POST /api/staff" do
    it "creates a staff member and parses name parts" do
      post "/api/staff", params: {name: "Dr. John Smith", status: "active", locale: "en", timezone: "Asia/Manila", commission_modifier: 5}

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["name"]).to be_present
      profile = Provider::Profile.find(body["id"])
      expect(profile.first_name).to eq("John")
      expect(profile.last_name).to eq("Smith")
    end

    it "creates email contact when provided" do
      post "/api/staff", params: {name: "Jane Doe", email: "jane@example.com"}

      staff = Provider::Profile.find(response.parsed_body["id"])
      expect(staff.contacts.email.identity).to eq("jane@example.com")
    end

    it "returns 422 with errors on invalid params" do
      post "/api/staff", params: {name: ""}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to be_present
    end
  end

  describe "PATCH /api/staff/:id" do
    let(:staff) { create(:provider_profile, :without_default_working_hours, name: "Old Name") }

    it "updates the staff member" do
      patch "/api/staff/#{staff.id}", params: {name: "New Name"}

      expect(response).to have_http_status(:ok)
      expect(staff.reload.name).to eq("New Name")
    end

    it "upserts email contact" do
      patch "/api/staff/#{staff.id}", params: {email: "new@example.com"}

      expect(staff.reload.contacts.email.identity).to eq("new@example.com")
    end
  end

  describe "DELETE /api/staff/:id" do
    it "destroys the staff member" do
      staff = create(:provider_profile, :without_default_working_hours)

      delete "/api/staff/#{staff.id}"

      expect(response).to have_http_status(:no_content)
      expect(Provider::Profile.find_by(id: staff.id)).to be_nil
    end

    it "returns 404 for unknown id" do
      delete "/api/staff/0"

      expect(response).to have_http_status(:not_found)
    end
  end
end
```

- [ ] **Step 2: Run the specs**

```bash
with-rvm bin/rspec spec/requests/api/staff_spec.rb
```

Expected: all examples pass.

- [ ] **Step 3: Fix any failures, then commit**

```bash
git add spec/requests/api/staff_spec.rb
git commit -m "test: add Api::StaffController request specs"
```

---

## Task 4: Api::Staff::WorkingHoursController

**Files:**
- Create: `app/controllers/api/staff/working_hours_controller.rb`

- [ ] **Step 1: Create the controller**

```ruby
# frozen_string_literal: true

module Api
  module Staff
    class WorkingHoursController < Api::BaseController
      before_action :set_staff
      before_action :set_working_hour, only: [:update, :destroy]

      def index
        render json: @staff.working_hours.order(:wday, :opening).map { |wh| serialize(wh) }
      end

      def create
        wh = @staff.working_hours.build(working_hour_params)
        if wh.save
          render json: serialize(wh), status: :created
        else
          render json: {errors: wh.errors.full_messages}, status: :unprocessable_entity
        end
      end

      def update
        if @working_hour.update(working_hour_params)
          render json: serialize(@working_hour)
        else
          render json: {errors: @working_hour.errors.full_messages}, status: :unprocessable_entity
        end
      end

      def destroy
        @working_hour.destroy!
        head :no_content
      end

      private

      def set_staff
        @staff = Provider::Profile.find(params[:staff_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:staff_not_found, :not_found)
      end

      def set_working_hour
        @working_hour = @staff.working_hours.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:working_hour_not_found, :not_found)
      end

      def working_hour_params
        permitted = params.permit(:wday, :opening, :closing, :slots, :timezone)
        permitted[:slots]    ||= 1
        permitted[:timezone] ||= Organization.current.timezone
        permitted
      end

      def serialize(wh)
        {
          id: wh.id,
          wday: wh.wday,
          opening: wh.opening,
          closing: wh.closing,
          slots: wh.slots,
          timezone: wh.timezone
        }
      end
    end
  end
end
```

- [ ] **Step 2: Commit**

```bash
git add app/controllers/api/staff/working_hours_controller.rb
git commit -m "feat: add Api::Staff::WorkingHoursController"
```

---

## Task 5: Working hours controller specs

**Files:**
- Create: `spec/requests/api/staff/working_hours_spec.rb`

- [ ] **Step 1: Write the spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::Staff::WorkingHoursController", type: :request do
  let(:account) { create(:account) }
  let(:staff)   { create(:provider_profile, :without_default_working_hours) }

  before { sign_in account }

  describe "GET /api/staff/:staff_id/working_hours" do
    it "returns working hours ordered by wday then opening" do
      create(:calendar_working_hour, owner: staff, wday: 1, opening: 14, closing: 17)
      create(:calendar_working_hour, owner: staff, wday: 1, opening: 9,  closing: 12)

      get "/api/staff/#{staff.id}/working_hours"

      expect(response).to have_http_status(:ok)
      openings = response.parsed_body.map { |wh| wh["opening"] }
      expect(openings).to eq([9, 14])
    end

    it "returns 404 when staff not found" do
      get "/api/staff/0/working_hours"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /api/staff/:staff_id/working_hours" do
    it "creates a working hour slot" do
      post "/api/staff/#{staff.id}/working_hours",
        params: {wday: 1, opening: 9, closing: 17, slots: 2}

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["wday"]).to eq(1)
      expect(body["opening"]).to eq(9)
      expect(body["slots"]).to eq(2)
    end

    it "defaults slots to 1 when not provided" do
      post "/api/staff/#{staff.id}/working_hours",
        params: {wday: 1, opening: 9, closing: 17}

      expect(response.parsed_body["slots"]).to eq(1)
    end

    it "defaults timezone to organization timezone when not provided" do
      post "/api/staff/#{staff.id}/working_hours",
        params: {wday: 1, opening: 9, closing: 17}

      expect(response.parsed_body["timezone"]).to eq(Organization.current.timezone)
    end
  end

  describe "PATCH /api/staff/:staff_id/working_hours/:id" do
    let(:wh) { create(:calendar_working_hour, owner: staff, wday: 1, opening: 9, closing: 17) }

    it "updates the working hour" do
      patch "/api/staff/#{staff.id}/working_hours/#{wh.id}",
        params: {opening: 10, closing: 18}

      expect(response).to have_http_status(:ok)
      expect(wh.reload.opening).to eq(10)
    end

    it "returns 404 for unknown working hour" do
      patch "/api/staff/#{staff.id}/working_hours/0", params: {opening: 10}

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE /api/staff/:staff_id/working_hours/:id" do
    it "destroys the working hour" do
      wh = create(:calendar_working_hour, owner: staff)

      delete "/api/staff/#{staff.id}/working_hours/#{wh.id}"

      expect(response).to have_http_status(:no_content)
      expect(Calendar::WorkingHour.find_by(id: wh.id)).to be_nil
    end
  end
end
```

- [ ] **Step 2: Run the specs**

```bash
with-rvm bin/rspec spec/requests/api/staff/working_hours_spec.rb
```

Expected: all examples pass.

- [ ] **Step 3: Commit**

```bash
git add spec/requests/api/staff/working_hours_spec.rb
git commit -m "test: add Api::Staff::WorkingHoursController request specs"
```

---

## Task 6: Frontend Staff API hooks

**Files:**
- Create: `app/frontend/features/Staff/useStaff.ts`
- Create: `app/frontend/features/Staff/WorkingHours/useWorkingHours.ts`

- [ ] **Step 1: Create useStaff.ts**

```typescript
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";

function csrfToken(): string {
  return (
    document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')
      ?.content ?? ""
  );
}

async function apiFetch(url: string, options: RequestInit = {}) {
  const res = await fetch(url, {
    ...options,
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      "X-CSRF-Token": csrfToken(),
      ...options.headers,
    },
    credentials: "same-origin",
  });
  if (!res.ok) {
    const body = await res.json().catch(() => ({}));
    throw Object.assign(new Error(`${res.status}`), { body });
  }
  return res.status === 204 ? null : res.json();
}

export type StaffMember = {
  id: number;
  code: string;
  name: string;
  status: "active" | "inactive" | null;
  locale?: string;
  timezone?: string;
  commission_modifier?: number;
  email?: string | null;
  phone?: string | null;
  address?: string | null;
};

export function useStaffList(q?: string) {
  return useQuery<StaffMember[]>({
    queryKey: ["staff", "list", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/staff?${params}`);
    },
  });
}

export function useStaffMember(id: number | string) {
  return useQuery<StaffMember>({
    queryKey: ["staff", id],
    queryFn: () => apiFetch(`/api/staff/${id}`),
  });
}

export function useCreateStaff() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/staff", { method: "POST", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}

export function useUpdateStaff(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/staff/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}

export function useDeleteStaff() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/staff/${id}`, { method: "DELETE" }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}
```

- [ ] **Step 2: Create useWorkingHours.ts**

```typescript
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";

function csrfToken(): string {
  return (
    document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')
      ?.content ?? ""
  );
}

async function apiFetch(url: string, options: RequestInit = {}) {
  const res = await fetch(url, {
    ...options,
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      "X-CSRF-Token": csrfToken(),
      ...options.headers,
    },
    credentials: "same-origin",
  });
  if (!res.ok) {
    const body = await res.json().catch(() => ({}));
    throw Object.assign(new Error(`${res.status}`), { body });
  }
  return res.status === 204 ? null : res.json();
}

export type WorkingHour = {
  id: number;
  wday: number;
  opening: number;
  closing: number;
  slots: number;
  timezone: string;
};

export function useWorkingHours(staffId: number | string) {
  return useQuery<WorkingHour[]>({
    queryKey: ["staff", staffId, "working-hours"],
    queryFn: () => apiFetch(`/api/staff/${staffId}/working_hours`),
  });
}

export function useCreateWorkingHour(staffId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/staff/${staffId}/working_hours`, {
        method: "POST",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", staffId, "working-hours"] }),
  });
}

export function useUpdateWorkingHour(staffId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...data }: { id: number } & Record<string, unknown>) =>
      apiFetch(`/api/staff/${staffId}/working_hours/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", staffId, "working-hours"] }),
  });
}

export function useDeleteWorkingHour(staffId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number) =>
      apiFetch(`/api/staff/${staffId}/working_hours/${id}`, {
        method: "DELETE",
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", staffId, "working-hours"] }),
  });
}
```

- [ ] **Step 3: Commit**

```bash
git add app/frontend/features/Staff/useStaff.ts app/frontend/features/Staff/WorkingHours/useWorkingHours.ts
git commit -m "feat: add Staff and WorkingHours React Query hooks"
```

---

## Task 7: StaffList + StaffPage

**Files:**
- Create: `app/frontend/features/Staff/StaffList.tsx`
- Create: `app/frontend/pages/StaffPage.tsx`

- [ ] **Step 1: Create StaffList.tsx**

```tsx
import { useState } from "react";
import { Link } from "react-router-dom";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";
import { Badge } from "@/components/catalyst/badge";
import {
  Dropdown,
  DropdownButton,
  DropdownItem,
  DropdownMenu,
  DropdownLabel,
  DropdownDivider,
} from "@/components/catalyst/dropdown";
import { Button } from "@/components/catalyst/button";
import { type StaffMember, useDeleteStaff } from "./useStaff";

type Props = {
  staff: StaffMember[];
};

export function StaffList({ staff }: Props) {
  const deleteMutation = useDeleteStaff();
  const [deletingId, setDeletingId] = useState<number | null>(null);

  function handleDelete(member: StaffMember) {
    if (!confirm(`Delete ${member.name}? This cannot be undone.`)) return;
    setDeletingId(member.id);
    deleteMutation.mutate(member.id, {
      onSettled: () => setDeletingId(null),
    });
  }

  if (staff.length === 0) {
    return (
      <p className="text-sm text-zinc-500 py-8 text-center">
        No staff members yet.
      </p>
    );
  }

  return (
    <Table>
      <TableHead>
        <TableRow>
          <TableHeader>Code</TableHeader>
          <TableHeader>Name</TableHeader>
          <TableHeader>Status</TableHeader>
          <TableHeader>
            <span className="sr-only">Actions</span>
          </TableHeader>
        </TableRow>
      </TableHead>
      <TableBody>
        {staff.map((member) => (
          <TableRow key={member.id}>
            <TableCell className="text-zinc-400 text-sm font-mono">
              {member.code}
            </TableCell>
            <TableCell className="font-medium">{member.name}</TableCell>
            <TableCell>
              <Badge color={member.status === "active" ? "green" : "zinc"}>
                {member.status ?? "—"}
              </Badge>
            </TableCell>
            <TableCell className="text-right space-x-2">
              <Button outline href={`/staff/${member.id}/edit`}>
                Edit
              </Button>
              <Dropdown>
                <DropdownButton outline aria-label="More options">
                  ⋮
                </DropdownButton>
                <DropdownMenu anchor="bottom end">
                  <DropdownItem href={`/staff/${member.id}/working-hours`}>
                    <DropdownLabel>Working Hours</DropdownLabel>
                  </DropdownItem>
                  <DropdownDivider />
                  <DropdownItem
                    onClick={() => handleDelete(member)}
                    disabled={deletingId === member.id}
                  >
                    <DropdownLabel className="text-red-600">
                      Delete
                    </DropdownLabel>
                  </DropdownItem>
                </DropdownMenu>
              </Dropdown>
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
```

- [ ] **Step 2: Create StaffPage.tsx**

```tsx
import { useState } from "react";
import { Link } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Heading } from "@/components/catalyst/text";
import { StaffList } from "@/features/Staff/StaffList";
import { useStaffList } from "@/features/Staff/useStaff";

export function StaffPage() {
  const [q, setQ] = useState("");
  const { data: staff = [], isLoading, error } = useStaffList(q || undefined);

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Staff</Heading>
        <Button href="/staff/new">+ New Staff</Button>
      </div>

      <Input
        placeholder="Search by name or code…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && (
        <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>
      )}
      {error && (
        <p className="text-sm text-red-500 py-8 text-center">
          Failed to load staff.
        </p>
      )}
      {!isLoading && !error && <StaffList staff={staff} />}
    </div>
  );
}
```

- [ ] **Step 3: Commit**

```bash
git add app/frontend/features/Staff/StaffList.tsx app/frontend/pages/StaffPage.tsx
git commit -m "feat: add StaffList and StaffPage"
```

---

## Task 8: StaffForm + StaffFormPage

**Files:**
- Create: `app/frontend/features/Staff/StaffForm.tsx`
- Create: `app/frontend/pages/StaffFormPage.tsx`

- [ ] **Step 1: Create StaffForm.tsx**

```tsx
import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Field, FieldGroup, Fieldset, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import { type StaffMember } from "./useStaff";

type FormValues = {
  name: string;
  status: string;
  locale: string;
  timezone: string;
  commission_modifier: number;
  email: string;
  phone: string;
  address: string;
};

type Props = {
  defaultValues?: Partial<StaffMember>;
  onSubmit: (data: FormValues) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function StaffForm({ defaultValues, onSubmit, isSubmitting, onCancel }: Props) {
  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: {
      name: defaultValues?.name ?? "",
      status: defaultValues?.status ?? "active",
      locale: defaultValues?.locale ?? "en",
      timezone: defaultValues?.timezone ?? "Asia/Manila",
      commission_modifier: defaultValues?.commission_modifier ?? 0,
      email: defaultValues?.email ?? "",
      phone: defaultValues?.phone ?? "",
      address: defaultValues?.address ?? "",
    },
  });

  useEffect(() => {
    if (defaultValues) reset({ ...defaultValues } as FormValues);
  }, [defaultValues?.id]);

  return (
    <form onSubmit={handleSubmit(onSubmit)} className="space-y-8">
      <Fieldset>
        <FieldGroup>
          <Field>
            <Label>Name</Label>
            <Input {...register("name")} placeholder="Full name" />
          </Field>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Settings
        </legend>
        <FieldGroup>
          <div className="grid grid-cols-2 gap-4">
            <Field>
              <Label>Status</Label>
              <Select {...register("status")}>
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </Select>
            </Field>
            <Field>
              <Label>Locale</Label>
              <Select {...register("locale")}>
                <option value="en">English</option>
                <option value="fil">Filipino</option>
              </Select>
            </Field>
          </div>
          <Field>
            <Label>Timezone</Label>
            <Select {...register("timezone")}>
              <option value="Asia/Manila">Asia/Manila</option>
              <option value="UTC">UTC</option>
            </Select>
          </Field>
          <Field>
            <Label>Commission Modifier (%)</Label>
            <Input
              type="number"
              min={0}
              max={40}
              {...register("commission_modifier", { valueAsNumber: true })}
            />
          </Field>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Contacts
        </legend>
        <FieldGroup>
          <Field>
            <Label>Email</Label>
            <Input type="email" {...register("email")} placeholder="email@example.com" />
          </Field>
          <Field>
            <Label>Phone</Label>
            <Input type="tel" {...register("phone")} placeholder="+63 900 000 0000" />
          </Field>
          <Field>
            <Label>Address</Label>
            <Input {...register("address")} placeholder="Full address" />
          </Field>
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" disabled={isSubmitting}>
          {isSubmitting ? "Saving…" : "Save Staff"}
        </Button>
      </div>
    </form>
  );
}
```

- [ ] **Step 2: Create StaffFormPage.tsx**

```tsx
import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/text";
import { Link } from "@/components/catalyst/link";
import { StaffForm } from "@/features/Staff/StaffForm";
import {
  useStaffMember,
  useCreateStaff,
  useUpdateStaff,
} from "@/features/Staff/useStaff";

export function StaffFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: staff } = useStaffMember(id!);
  const createMutation = useCreateStaff();
  const updateMutation = useUpdateStaff(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: () => navigate("/staff"),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href="/staff" className="text-sm text-zinc-500 hover:text-zinc-900">
          ← Back to Staff
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${staff?.name ?? "Staff"}` : "New Staff"}
        </Heading>
      </div>

      <StaffForm
        defaultValues={isEdit ? staff : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/staff")}
      />
    </div>
  );
}
```

- [ ] **Step 3: Install react-hook-form if not present**

```bash
grep "react-hook-form" /Users/qen/Projects/recursiveloop/care_connect/package.json
```

If not found, install it:

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && pnpm add react-hook-form
```

- [ ] **Step 4: Commit**

```bash
git add app/frontend/features/Staff/StaffForm.tsx app/frontend/pages/StaffFormPage.tsx
git commit -m "feat: add StaffForm and StaffFormPage"
```

---

## Task 9: WorkingHourForm

**Files:**
- Create: `app/frontend/features/Staff/WorkingHours/WorkingHourForm.tsx`

The days of the week for the `wday` select (matches `Calendar::WDAY`):
```
0 = Sunday, 1 = Monday, 2 = Tuesday, 3 = Wednesday,
4 = Thursday, 5 = Friday, 6 = Saturday
```

`opening` and `closing` are stored as integer hours (`9`, `17`). The form uses `HH:MM` `<input type="time">` strings and converts: `"09:00" → 9` on submit, `9 → "09:00"` on load.

- [ ] **Step 1: Create WorkingHourForm.tsx**

```tsx
import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Field, FieldGroup, Fieldset, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import { type WorkingHour } from "./useWorkingHours";
import {
  useCreateWorkingHour,
  useUpdateWorkingHour,
} from "./useWorkingHours";

const WDAYS = [
  { value: 0, label: "Sunday" },
  { value: 1, label: "Monday" },
  { value: 2, label: "Tuesday" },
  { value: 3, label: "Wednesday" },
  { value: 4, label: "Thursday" },
  { value: 5, label: "Friday" },
  { value: 6, label: "Saturday" },
];

function toTimeString(hour: number): string {
  return String(hour).padStart(2, "0") + ":00";
}

function fromTimeString(time: string): number {
  return parseInt(time.split(":")[0], 10);
}

type FormValues = {
  wday: number;
  opening: string;
  closing: string;
  slots?: number;
  timezone?: string;
};

type Props = {
  staffId: number | string;
  showSlots?: boolean;
  showTimezone?: boolean;
  workingHour?: WorkingHour | null;
  onSave: () => void;
  onCancel: () => void;
};

export function WorkingHourForm({
  staffId,
  showSlots = false,
  showTimezone = false,
  workingHour = null,
  onSave,
  onCancel,
}: Props) {
  const isEdit = workingHour !== null;
  const createMutation = useCreateWorkingHour(staffId);
  const updateMutation = useUpdateWorkingHour(staffId);
  const mutation = isEdit ? updateMutation : createMutation;

  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: workingHour
      ? {
          wday: workingHour.wday,
          opening: toTimeString(workingHour.opening),
          closing: toTimeString(workingHour.closing),
          slots: workingHour.slots,
          timezone: workingHour.timezone,
        }
      : {
          wday: 1,
          opening: "09:00",
          closing: "17:00",
          slots: 1,
        },
  });

  useEffect(() => {
    if (workingHour) {
      reset({
        wday: workingHour.wday,
        opening: toTimeString(workingHour.opening),
        closing: toTimeString(workingHour.closing),
        slots: workingHour.slots,
        timezone: workingHour.timezone,
      });
    } else {
      reset({ wday: 1, opening: "09:00", closing: "17:00", slots: 1 });
    }
  }, [workingHour?.id]);

  function onSubmit(values: FormValues) {
    const payload: Record<string, unknown> = {
      wday: Number(values.wday),
      opening: fromTimeString(values.opening),
      closing: fromTimeString(values.closing),
    };
    if (showSlots && values.slots !== undefined) payload.slots = values.slots;
    if (showTimezone && values.timezone) payload.timezone = values.timezone;
    if (isEdit) {
      updateMutation.mutate(
        { id: workingHour!.id, ...payload },
        { onSuccess: onSave }
      );
    } else {
      createMutation.mutate(payload, { onSuccess: onSave });
    }
  }

  return (
    <form onSubmit={handleSubmit(onSubmit)} className="space-y-4 border rounded-lg p-4 bg-zinc-50 dark:bg-zinc-800">
      <Fieldset>
        <FieldGroup>
          <div className="grid grid-cols-3 gap-4">
            <Field>
              <Label>Day</Label>
              <Select {...register("wday", { valueAsNumber: true })}>
                {WDAYS.map(({ value, label }) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </Select>
            </Field>
            <Field>
              <Label>From</Label>
              <Input type="time" {...register("opening")} />
            </Field>
            <Field>
              <Label>To</Label>
              <Input type="time" {...register("closing")} />
            </Field>
          </div>

          {showSlots && (
            <Field>
              <Label>Slots</Label>
              <Input
                type="number"
                min={1}
                {...register("slots", { valueAsNumber: true })}
              />
            </Field>
          )}

          {showTimezone && (
            <Field>
              <Label>Timezone</Label>
              <Select {...register("timezone")}>
                <option value="Asia/Manila">Asia/Manila</option>
                <option value="UTC">UTC</option>
              </Select>
            </Field>
          )}
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" disabled={mutation.isPending}>
          {mutation.isPending ? "Saving…" : "Save"}
        </Button>
      </div>
    </form>
  );
}
```

- [ ] **Step 2: Commit**

```bash
git add app/frontend/features/Staff/WorkingHours/WorkingHourForm.tsx
git commit -m "feat: add reusable WorkingHourForm component"
```

---

## Task 10: WorkingHourList + WorkingHoursPage

**Files:**
- Create: `app/frontend/features/Staff/WorkingHours/WorkingHourList.tsx`
- Create: `app/frontend/pages/WorkingHoursPage.tsx`

- [ ] **Step 1: Create WorkingHourList.tsx**

```tsx
import { useState } from "react";
import { Button } from "@/components/catalyst/button";
import { type WorkingHour, useDeleteWorkingHour } from "./useWorkingHours";

const WDAY_LABELS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

function formatHour(hour: number): string {
  return String(hour).padStart(2, "0") + ":00";
}

type Props = {
  staffId: number | string;
  workingHours: WorkingHour[];
  showSlots?: boolean;
  onEdit: (wh: WorkingHour) => void;
};

export function WorkingHourList({ staffId, workingHours, showSlots = false, onEdit }: Props) {
  const deleteMutation = useDeleteWorkingHour(staffId);
  const [deletingId, setDeletingId] = useState<number | null>(null);

  function handleDelete(wh: WorkingHour) {
    if (!confirm("Remove this time slot?")) return;
    setDeletingId(wh.id);
    deleteMutation.mutate(wh.id, { onSettled: () => setDeletingId(null) });
  }

  const grouped = WDAY_LABELS.reduce<Record<string, WorkingHour[]>>((acc, label, idx) => {
    acc[label] = workingHours.filter((wh) => wh.wday === idx);
    return acc;
  }, {});

  return (
    <div className="space-y-4">
      {WDAY_LABELS.map((day) => (
        <div key={day}>
          <h3 className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-1">{day}</h3>
          {grouped[day].length === 0 ? (
            <p className="text-xs text-zinc-400 pl-2">(no slots)</p>
          ) : (
            <div className="space-y-1">
              {grouped[day].map((wh) => (
                <div
                  key={wh.id}
                  className="flex items-center gap-4 pl-2 text-sm text-zinc-600 dark:text-zinc-300"
                >
                  <span className="font-mono">
                    {formatHour(wh.opening)} – {formatHour(wh.closing)}
                  </span>
                  {showSlots && (
                    <span className="text-zinc-400 text-xs">slots: {wh.slots}</span>
                  )}
                  <div className="ml-auto flex gap-2">
                    <Button outline onClick={() => onEdit(wh)}>
                      Edit
                    </Button>
                    <Button
                      outline
                      onClick={() => handleDelete(wh)}
                      disabled={deletingId === wh.id}
                    >
                      Delete
                    </Button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      ))}
    </div>
  );
}
```

- [ ] **Step 2: Create WorkingHoursPage.tsx**

```tsx
import { useState } from "react";
import { useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/text";
import { Link } from "@/components/catalyst/link";
import { Button } from "@/components/catalyst/button";
import { WorkingHourList } from "@/features/Staff/WorkingHours/WorkingHourList";
import { WorkingHourForm } from "@/features/Staff/WorkingHours/WorkingHourForm";
import { useWorkingHours, type WorkingHour } from "@/features/Staff/WorkingHours/useWorkingHours";
import { useStaffMember } from "@/features/Staff/useStaff";

export function WorkingHoursPage() {
  const { id } = useParams<{ id: string }>();
  const staffId = id!;

  const { data: staff } = useStaffMember(staffId);
  const { data: workingHours = [], isLoading } = useWorkingHours(staffId);

  const [showForm, setShowForm] = useState(false);
  const [editingSlot, setEditingSlot] = useState<WorkingHour | null>(null);

  function openAdd() {
    setEditingSlot(null);
    setShowForm(true);
  }

  function openEdit(wh: WorkingHour) {
    setEditingSlot(wh);
    setShowForm(true);
  }

  function closeForm() {
    setShowForm(false);
    setEditingSlot(null);
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href={`/staff/${staffId}/edit`} className="text-sm text-zinc-500 hover:text-zinc-900">
          ← {staff?.name ?? "Staff"} ({staff?.code})
        </Link>
        <div className="flex items-center justify-between mt-2">
          <Heading>Working Hours</Heading>
          <Button onClick={openAdd}>+ Add Slot</Button>
        </div>
      </div>

      {showForm && (
        <WorkingHourForm
          staffId={staffId}
          showSlots={true}
          showTimezone={false}
          workingHour={editingSlot}
          onSave={closeForm}
          onCancel={closeForm}
        />
      )}

      {isLoading ? (
        <p className="text-sm text-zinc-500 text-center py-8">Loading…</p>
      ) : (
        <WorkingHourList
          staffId={staffId}
          workingHours={workingHours}
          showSlots={true}
          onEdit={openEdit}
        />
      )}
    </div>
  );
}
```

- [ ] **Step 3: Commit**

```bash
git add app/frontend/features/Staff/WorkingHours/WorkingHourList.tsx app/frontend/pages/WorkingHoursPage.tsx
git commit -m "feat: add WorkingHourList and WorkingHoursPage"
```

---

## Task 11: Wire routes in App.tsx

**Files:**
- Modify: `app/frontend/App.tsx`

- [ ] **Step 1: Update App.tsx**

Add imports at the top:

```tsx
import { StaffPage } from "@/pages/StaffPage";
import { StaffFormPage } from "@/pages/StaffFormPage";
import { WorkingHoursPage } from "@/pages/WorkingHoursPage";
```

Replace the placeholder `/staff/*` route:

```tsx
// Before:
<Route path="/staff/*" element={<div>Staff</div>} />

// After:
<Route path="/staff" element={<StaffPage />} />
<Route path="/staff/new" element={<StaffFormPage />} />
<Route path="/staff/:id/edit" element={<StaffFormPage />} />
<Route path="/staff/:id/working-hours" element={<WorkingHoursPage />} />
```

- [ ] **Step 2: Start the dev server and verify**

```bash
bin/dev
```

Visit `/app/staff` and verify:
- Staff list renders (empty state or data)
- "New Staff" link navigates to the form
- The form submits and redirects back to the list
- Edit link loads the form with existing data
- `⋮ → Working Hours` navigates to the working hours page
- Working hours page lists slots grouped by day
- Add Slot and Edit inline form renders/saves correctly
- Delete removes the slot without page reload

- [ ] **Step 3: Run rubocop on changed Ruby files**

```bash
with-rvm bin/rubocop app/controllers/api/staff_controller.rb app/controllers/api/staff/working_hours_controller.rb app/domains/provider/models/profile.rb
```

Fix any offenses.

- [ ] **Step 4: Commit**

```bash
git add app/frontend/App.tsx app/frontend/pages/StaffPage.tsx app/frontend/pages/StaffFormPage.tsx app/frontend/pages/WorkingHoursPage.tsx
git commit -m "feat: wire Staff and WorkingHours routes into App"
```

---

## Self-Review Notes

- **Spec coverage:** All spec sections covered — routes (Task 1), Staff CRUD (Tasks 2–3), WorkingHours CRUD (Tasks 4–5), all UI components (Tasks 6–11).
- **`showSlots` / `showTimezone` defaults:** Both default to `false` in `WorkingHourForm`. `WorkingHoursPage` passes `showSlots={true}` explicitly. API defaults `slots → 1`, `timezone → Organization.current.timezone`.
- **Time conversion:** `opening`/`closing` are integer hours. `toTimeString(9) → "09:00"`, `fromTimeString("09:00") → 9` — handled in `WorkingHourForm`.
- **react-hook-form:** Task 8 Step 3 checks and installs if missing.
- **Contact address:** `full_address=` setter (from `FullAddress` concern) accepts a plain address string and parses it into `address_line_1`, `city`, etc. via the `Postal::Parser`.
