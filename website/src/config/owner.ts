/**
 * Facts only the owner can supply. A null leaves the sentence out, or uses
 * wording that is true without it. `npm run check:launch` lists what's missing.
 */
interface OwnerFacts {
  /** What we promise about answering email, e.g. "within two working days". */
  supportResponse: string | null;
  /** Company that hosts the production database, and the country it's in. */
  dataHost: string | null;
  dataCountry: string | null;
  /** How long the oldest database backup is kept, e.g. "8 weeks". See DEPLOYMENT.md, Database backup. */
  backupRetention: string | null;
  /** How long the web server and sign-in software on our server keep their logs, e.g. "14 days". */
  serverLogRetention: string | null;
  /** Shown in the privacy policy and terms. */
  postalAddress: string | null;
  /** State whose law governs the terms, and the county whose courts hear disputes. */
  governingState: string | null;
  governingCounty: string | null;
}

export const owner: OwnerFacts = {
  supportResponse: null,
  dataHost: null,
  dataCountry: null,
  backupRetention: null,
  serverLogRetention: null,
  postalAddress: null,
  governingState: null,
  governingCounty: null,
};
