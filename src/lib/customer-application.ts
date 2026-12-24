export type ApplicationValues = {
  fullName: string;
  businessName: string;
  description: string;
  email: string;
  phone: string;
  website: string;
  stateId: string;
  city: string;
  categoryId: string;
};

export type ApplicationState = {
  message: string;
  success: boolean;
  values: ApplicationValues;
};

export const emptyApplication: ApplicationValues = {
  fullName: "", businessName: "", description: "", email: "", phone: "",
  website: "", stateId: "", city: "", categoryId: "",
};

export function readApplication(form: FormData): ApplicationValues {
  const field = (name: keyof ApplicationValues) => {
    const value = form.get(name);
    return typeof value === "string" ? value.trim() : "";
  };
  return {
    fullName: field("fullName"), businessName: field("businessName"),
    description: field("description"), email: field("email").toLowerCase(),
    phone: field("phone"), website: field("website"), stateId: field("stateId"),
    city: field("city"), categoryId: field("categoryId"),
  };
}

export function validateApplication(values: ApplicationValues): string | null {
  const inRange = (value: string, max: number) => value.length > 0 && value.length <= max;
  if (!inRange(values.fullName, 120)) return "Enter your full name (up to 120 characters).";
  if (!inRange(values.businessName, 160)) return "Enter your business or organization name (up to 160 characters).";
  if (!inRange(values.description, 500)) return "Enter a business description of up to 500 characters.";
  if (values.email.length > 254 || !/^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$/.test(values.email))
    return "Enter a valid email address.";
  const digits = values.phone.replace(/[^0-9]/g, "");
  if (values.phone.length > 30 || !/^\+?[0-9 ()-]+$/.test(values.phone) || digits.length < 7 || digits.length > 15)
    return "Enter a valid phone number.";
  if (values.website) {
    if (values.website.length > 2048 || /\s/.test(values.website)) return "Enter a valid website URL.";
    try {
      const url = new URL(values.website);
      if (!["http:", "https:"].includes(url.protocol) || !url.hostname || url.username || url.password || url.href.length > 2048)
        return "Enter a valid HTTP or HTTPS website URL without credentials.";
    } catch {
      return "Enter a valid HTTP or HTTPS website URL.";
    }
  }
  if (!/^[1-9][0-9]{0,4}$/.test(values.stateId) || Number(values.stateId) > 32767)
    return "Select a valid state.";
  if (!inRange(values.city, 100)) return "Enter your city (up to 100 characters).";
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(values.categoryId))
    return "Select a valid business category.";
  return null;
}
