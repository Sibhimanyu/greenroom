'use strict';
// Who may use the labs features (list of labs and laptops, asking, hosting, crew, creating a lab): people of the company's own email domains,
// from the LAB_EMAIL_DOMAINS setting (comma separated). Those routes are not built yet; each must call mayUseLabs with the email of the person the
// SERVER signed in (auth.userFor), never one the page or the Mac sent. Uploading, watching and sharing recordings are NOT limited by this. Pure.
const NAME = /^[a-z0-9-]+(\.[a-z0-9-]+)+$/i;   // ASCII only, so that lower-casing cannot turn a look-alike letter into a real one

// The setting's text (or a list) -> the domains in it, lower case. Anything that is not a plain domain name is left out.
function labDomains(setting) {
  return (Array.isArray(setting) ? setting : String(setting || '').split(',')).map((d) => String(d).trim()).filter((d) => NAME.test(d)).map((d) => d.toLowerCase());
}

// True only when what follows the last @ is exactly one of the domains. No domains: nobody.
function mayUseLabs(email, domains) {
  if (typeof email !== 'string') return false;
  const e = email.trim(), at = e.lastIndexOf('@');
  const domain = e.slice(at + 1);
  return at > 0 && NAME.test(domain) && labDomains(domains).includes(domain.toLowerCase());
}

module.exports = { mayUseLabs, labDomains };
