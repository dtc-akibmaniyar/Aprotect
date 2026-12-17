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
                   Location__r.Name, Location__r.Site_Code__c, Location__r.City__c,
                   Location__r.Province__c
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
}