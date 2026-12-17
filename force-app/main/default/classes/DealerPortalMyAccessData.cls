/**
 * DealerPortalMyAccessData
 *
 * Narrow `without sharing` read helper for DealerPortalMyAccessController.
 *
 * WHY `without sharing` IS GENUINELY REQUIRED HERE:
 *   1. Contact_Location__c, Dealer_Coverage__c and Dealer_Location__c are
 *      External-Sharing = Private and have NO sharing rules. A Partner Community
 *      user calling the main `with sharing` controller gets zero rows from those
 *      objects, even for the user's own contact/dealer. The portal must still
 *      show the user their own location, so those three reads live here.
 *   2. Application__c is also External-Sharing = Private; the effective scope
 *      count must apply PortalApplicationAccess.portalScopeClause (the portal
 *      rule), not the user's sharing rows.
 *
 * The access checklist never reads PermissionSetAssignment: access is derived
 * solely from the running user's own Contact.Features__c values, which the main
 * controller reads with sharing.
 *
 * SECURITY: every method is scoped to ids resolved by the main controller from
 * UserInfo.getUserId() (own user -> own contact -> own dealer account). Nothing
 * here is @AuraEnabled, so the LWC cannot call it or pass another user's id.
 */
public without sharing class DealerPortalMyAccessData {

    public static List<Contact_Location__c> getContactLocations(Id contactId) {
        if (contactId == null) {
            return new List<Contact_Location__c>();
        }
        return [
            SELECT Id, Name, Is_Primary__c, Is_Active__c, Active_From__c, Active_To__c,
                   Location__c,
                   Location__r.Name, Location__r.Site_Code__c, Location__r.City__c,
                   Location__r.Province__c, Location__r.Street__c, Location__r.Postal_Code__c,
                   Location__r.Location_Status__c
            FROM Contact_Location__c
            WHERE Contact__c = :contactId
            ORDER BY Is_Primary__c DESC, Name ASC
        ];
    }

    public static List<Dealer_Coverage__c> getDealerCoverage(Id dealerAccountId) {
        if (dealerAccountId == null) {
            return new List<Dealer_Coverage__c>();
        }
        return [
            SELECT Id, Name, Coverage_Type__c, Is_Active__c, Active_From__c, Active_To__c,
                   Location__c,
                   Location__r.Name, Location__r.Site_Code__c, Location__r.City__c,
                   Location__r.Province__c, Location__r.Street__c, Location__r.Postal_Code__c,
                   Location__r.Location_Status__c
            FROM Dealer_Coverage__c
            WHERE Dealer__c = :dealerAccountId
            ORDER BY Is_Active__c DESC, Name ASC
        ];
    }

    /**
     * Applies a pre-computed Contact.Features__c value to one contact.
     * Called ONLY by DealerPortalMyAccessController after it has verified that
     * the running user's own Contact carries the Dealer Principal role (for the
     * self view) or that the running Dealer Principal is allowed to manage the
     * target contact (for the dealer team view). Only Features__c is written.
     */
    public static void updateContactFeatures(Id contactId, String featuresValue) {
        if (contactId == null) {
            return;
        }
        Contact toUpdate = new Contact(Id = contactId);
        toUpdate.Features__c = String.isBlank(featuresValue) ? null : featuresValue;
        update toUpdate;
    }

    /**
     * Applies a pre-computed Contact.Portal_Roles__c value to one contact.
     * Called ONLY after DealerPortalMyAccessController has verified the running
     * Dealer Principal and the target contact's account/portal-user eligibility.
     */
    public static void updateContactRoles(Id contactId, String rolesValue) {
        if (contactId == null) {
            return;
        }
        Contact toUpdate = new Contact(Id = contactId);
        toUpdate.Portal_Roles__c = String.isBlank(rolesValue) ? null : rolesValue;
        update toUpdate;
    }

    /**
     * Returns every contact under a dealer account except the given contact
     * (the running user's own contact), ordered by name. without sharing
     * because the portal profile cannot read sibling contacts through sharing.
     */
    public static List<Contact> getAccountContacts(Id dealerAccountId, Id excludeContactId) {
        if (dealerAccountId == null) {
            return new List<Contact>();
        }
        return [
            SELECT Id, Name, FirstName, LastName, Email, Title, AccountId,
                   Portal_Roles__c, Features__c
            FROM Contact
            WHERE AccountId = :dealerAccountId
              AND Id != :excludeContactId
            ORDER BY Name ASC
        ];
    }

    /**
     * Active portal users (UserType = 'PowerPartner') keyed by ContactId.
     * Inactive users and internal users are excluded.
     */
    public static Map<Id, User> getActivePortalUsersByContact(Set<Id> contactIds) {
        Map<Id, User> byContact = new Map<Id, User>();
        if (contactIds == null || contactIds.isEmpty()) {
            return byContact;
        }
        for (User u : [
            SELECT Id, Name, Email, IsActive, UserType, ContactId
            FROM User
            WHERE ContactId IN :contactIds
              AND IsActive = true
              AND UserType = 'PowerPartner'
            ORDER BY Name ASC
        ]) {
            if (u.ContactId != null && !byContact.containsKey(u.ContactId)) {
                byContact.put(u.ContactId, u);
            }
        }
        return byContact;
    }

    /** True when the contact has an active linked portal user. */
    public static Boolean hasActivePortalUser(Id contactId) {
        if (contactId == null) {
            return false;
        }
        List<User> users = [
            SELECT Id
            FROM User
            WHERE ContactId = :contactId
              AND IsActive = true
              AND UserType = 'PowerPartner'
            LIMIT 1
        ];
        return !users.isEmpty();
    }

    /** Reads the access fields of one contact for server-side authorization. */
    public static Contact getContactAccess(Id contactId) {
        if (contactId == null) {
            return null;
        }
        List<Contact> contacts = [
            SELECT Id, Name, Email, Title, AccountId, Portal_Roles__c, Features__c
            FROM Contact
            WHERE Id = :contactId
            LIMIT 1
        ];
        return contacts.isEmpty() ? null : contacts[0];
    }

    /**
     * Counts Application__c records in the portal scope of the given context,
     * using the exact SOQL clause the portal list view uses
     * (PortalApplicationAccess.portalScopeClause). Internal users have no extra
     * clause and count all applications.
     */
    public static Integer countApplicationsInScope(PortalApplicationAccess.PortalContext ctx) {
        if (ctx == null) {
            return 0;
        }
        Id dealerAccountId = ctx.accountId;
        Id repContactId = ctx.contactId;
        Id meUserId = ctx.userId;
        String scope = PortalApplicationAccess.portalScopeClause(ctx);
        if (scope == null) {
            return [SELECT COUNT() FROM Application__c];
        }
        return Database.countQuery('SELECT COUNT() FROM Application__c WHERE ' + scope);
    }

    // ------------------------------------------- dealer location data helpers

    /**
     * Location ids already mapped to each contact (Contact_Location__c),
     * keyed by ContactId. Used to show the current location selection on the
     * dealer team rows.
     */
    public static Map<Id, List<String>> getContactLocationIds(Set<Id> contactIds) {
        Map<Id, List<String>> byContact = new Map<Id, List<String>>();
        if (contactIds == null || contactIds.isEmpty()) {
            return byContact;
        }
        for (Contact_Location__c cl : [
            SELECT Contact__c, Location__c
            FROM Contact_Location__c
            WHERE Contact__c IN :contactIds
            ORDER BY Is_Primary__c DESC, Name ASC
        ]) {
            if (cl.Contact__c == null || cl.Location__c == null) {
                continue;
            }
            List<String> ids = byContact.containsKey(cl.Contact__c)
                ? byContact.get(cl.Contact__c)
                : new List<String>();
            if (!ids.contains(cl.Location__c)) {
                ids.add(cl.Location__c);
            }
            byContact.put(cl.Contact__c, ids);
        }
        return byContact;
    }

    /** Finds a dealer location by its site code (case-insensitive). */
    public static Dealer_Location__c findLocationBySiteCode(String siteCode) {
        if (String.isBlank(siteCode)) {
            return null;
        }
        List<Dealer_Location__c> rows = [
            SELECT Id, Name, Site_Code__c
            FROM Dealer_Location__c
            WHERE Site_Code__c = :siteCode
            LIMIT 1
        ];
        return rows.isEmpty() ? null : rows[0];
    }

    /**
     * Returns the location only when a Dealer_Coverage__c row links it to the
     * given dealer account. Any other location id resolves to null.
     */
    public static Dealer_Location__c getAccountLocation(Id dealerAccountId, Id locationId) {
        if (dealerAccountId == null || locationId == null) {
            return null;
        }
        List<Dealer_Location__c> rows = [
            SELECT Id, Name, Site_Code__c, City__c, Province__c, Street__c,
                   Postal_Code__c, Location_Status__c
            FROM Dealer_Location__c
            WHERE Id = :locationId
              AND Id IN (
                  SELECT Location__c
                  FROM Dealer_Coverage__c
                  WHERE Dealer__c = :dealerAccountId
              )
            LIMIT 1
        ];
        return rows.isEmpty() ? null : rows[0];
    }

    /**
     * Creates a Dealer_Location__c and the Dealer_Coverage__c row that puts it
     * under the dealer account. Called ONLY by DealerPortalMyAccessController
     * after it has verified the running Dealer Principal and validated the
     * values. Both records are created in one transaction.
     */
    public static void createLocationWithCoverage(
            Id dealerAccountId, String locationName, String siteCode, String street,
            String city, String province, String postalCode, String locationStatus,
            String coverageType, Date activeFrom) {
        if (dealerAccountId == null) {
            return;
        }
        Date startDate = activeFrom == null ? Date.today() : activeFrom;

        Dealer_Location__c location = new Dealer_Location__c();
        location.Name = locationName;
        location.Site_Code__c = siteCode;
        location.Street__c = street;
        location.City__c = city;
        location.Province__c = province;
        location.Postal_Code__c = postalCode;
        location.Location_Status__c = locationStatus;
        location.Location_Key__c = limitText('LOC-' + siteCode, 255);
        insert location;

        Account dealer = [
            SELECT Id, Name
            FROM Account
            WHERE Id = :dealerAccountId
            LIMIT 1
        ];
        String dealerName = dealer != null && String.isNotBlank(dealer.Name)
            ? dealer.Name : 'Dealer';

        Dealer_Coverage__c coverage = new Dealer_Coverage__c();
        coverage.Name = limitText(
            dealerName + ' | ' + locationName + ' | ' + coverageType, 80);
        coverage.Dealer__c = dealerAccountId;
        coverage.Location__c = location.Id;
        coverage.Coverage_Type__c = coverageType;
        coverage.Active_From__c = startDate;
        coverage.Active_Key__c = limitText(
            'CV-' + dealerAccountId + '-' + siteCode + '-' + dateKey(startDate), 255);
        insert coverage;
    }

    /**
     * Adds a Contact_Location__c link for one contact and one dealer location.
     * Idempotent: an existing link for the same pair is left untouched. The
     * first location added to a contact becomes its primary location; later
     * ones are secondary.
     */
    public static void addContactLocation(Id contactId, Dealer_Location__c location) {
        if (contactId == null || location == null || location.Id == null) {
            return;
        }
        List<Contact_Location__c> existing = [
            SELECT Id
            FROM Contact_Location__c
            WHERE Contact__c = :contactId
              AND Location__c = :location.Id
            LIMIT 1
        ];
        if (!existing.isEmpty()) {
            return;
        }

        Integer existingCount = [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c = :contactId
        ];
        Boolean isPrimary = existingCount == 0;
        String siteCode = String.isBlank(location.Site_Code__c) ? 'SITE' : location.Site_Code__c;
        Date today = Date.today();

        Contact contact = [
            SELECT Id, Name
            FROM Contact
            WHERE Id = :contactId
            LIMIT 1
        ];

        Contact_Location__c link = new Contact_Location__c();
        link.Name = limitText(
            contact.Name + ' | ' + siteCode + ' | ' + (isPrimary ? 'Primary' : 'Secondary'), 80);
        link.Contact__c = contactId;
        link.Location__c = location.Id;
        link.Is_Primary__c = isPrimary;
        link.Active_From__c = today;
        link.Active_Key__c = limitText(
            'CL-' + contactId + '-' + siteCode + '-' + dateKey(today), 255);
        insert link;
    }

    /**
     * Removes the Contact_Location__c link(s) for one contact and one location.
     * When the removed link was primary and other locations remain, the first
     * remaining location is promoted to primary so the contact keeps a primary
     * location.
     */
    public static void removeContactLocation(Id contactId, Id locationId) {
        if (contactId == null || locationId == null) {
            return;
        }
        List<Contact_Location__c> links = [
            SELECT Id, Is_Primary__c
            FROM Contact_Location__c
            WHERE Contact__c = :contactId
              AND Location__c = :locationId
        ];
        if (links.isEmpty()) {
            return;
        }
        Boolean removedPrimary = false;
        for (Contact_Location__c link : links) {
            if (link.Is_Primary__c == true) {
                removedPrimary = true;
            }
        }
        delete links;

        if (!removedPrimary) {
            return;
        }
        List<Contact_Location__c> remaining = [
            SELECT Id, Is_Primary__c
            FROM Contact_Location__c
            WHERE Contact__c = :contactId
            ORDER BY Name ASC
        ];
        if (remaining.isEmpty()) {
            return;
        }
        for (Contact_Location__c link : remaining) {
            if (link.Is_Primary__c == true) {
                return; // another primary already exists
            }
        }
        Contact_Location__c promote = remaining[0];
        promote.Is_Primary__c = true;
        update promote;
    }

    private static String dateKey(Date value) {
        Date d = value == null ? Date.today() : value;
        return String.valueOf(d).replace('-', '');
    }

    private static String limitText(String value, Integer maxLength) {
        if (value == null) {
            return null;
        }
        return value.length() <= maxLength ? value : value.substring(0, maxLength);
    }
}