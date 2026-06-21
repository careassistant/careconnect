import { UNASSIGNED, groupKeyOf, resolveDrop } from "../queueDnd";

const booking = {
  queue_id: "Q-1",
  customer_code: "CM1",
  pro_code: "P-1",
};

describe("groupKeyOf", () => {
  it("returns the pro_code when present", () => {
    expect(groupKeyOf(booking)).toBe("P-1");
  });

  it("returns the unassigned key when pro_code is missing", () => {
    expect(groupKeyOf({ ...booking, pro_code: null })).toBe(UNASSIGNED);
  });
});

describe("resolveDrop", () => {
  it("builds a transfer payload when dropped on a different provider group", () => {
    expect(resolveDrop(booking, "P-2")).toEqual({
      queueId: "Q-1",
      customer_code: "CM1",
      provider_code: "P-2",
    });
  });

  it("uses 'generic' as provider_code when dropped on the unassigned group", () => {
    expect(resolveDrop(booking, UNASSIGNED)).toEqual({
      queueId: "Q-1",
      customer_code: "CM1",
      provider_code: "generic",
    });
  });

  it("returns null when dropped on the booking's own group (no-op)", () => {
    expect(resolveDrop(booking, "P-1")).toBeNull();
  });

  it("returns null for an unassigned booking dropped back on unassigned", () => {
    expect(resolveDrop({ ...booking, pro_code: null }, UNASSIGNED)).toBeNull();
  });

  it("returns null when there is no booking or no drop target", () => {
    expect(resolveDrop(null, "P-2")).toBeNull();
    expect(resolveDrop(booking, null)).toBeNull();
  });
});
