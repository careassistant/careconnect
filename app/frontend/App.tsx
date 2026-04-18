import { Outlet, Route, Routes } from "react-router-dom";

import { DefaultLayout } from "@/layouts/DefaultLayout";
import { ChatLayout } from "@/layouts/ChatLayout";
import { type Section } from "@/components/SectionProvider";
import { Providers } from "@/providers";

// import { HomePage } from "@/pages/HomePage";
import { ChatPage } from "@/pages/ChatPage";
import { QuickstartPage } from "@/pages/QuickstartPage";
import { SdksPage } from "@/pages/SdksPage";
import { AuthenticationPage } from "@/pages/AuthenticationPage";
import { PaginationPage } from "@/pages/PaginationPage";
import { ErrorsPage } from "@/pages/ErrorsPage";
import { WebhooksPage } from "@/pages/WebhooksPage";
import { ContactsPage } from "@/pages/ContactsPage";
import { ConversationsPage } from "@/pages/ConversationsPage";
import { MessagesPage } from "@/pages/MessagesPage";
import { GroupsPage } from "@/pages/GroupsPage";
import { AttachmentsPage } from "@/pages/AttachmentsPage";
import { OrderPaymentPanel } from "@/features/Chat/OrderPaymentPanel";
import { InvoicePanel } from "@/features/Chat/InvoicePanel";
import { OrderCheckoutPanel } from "@/features/Chat/OrderCheckoutPanel";

const allSections: Record<string, Array<Section>> = {
  "/": [
    { title: "Guides", id: "guides" },
    { title: "Resources", id: "resources" },
  ],
  "/quickstart": [
    { title: "Choose your client", id: "choose-your-client" },
    {
      title: "Making your first API request",
      id: "making-your-first-api-request",
    },
  ],
  "/authentication": [
    { title: "Basic authentication", id: "basic-authentication" },
    { title: "OAuth2 with bearer token", id: "oauth2-with-bearer-token" },
  ],
  "/pagination": [
    { title: "Manual pagination", id: "manual-pagination" },
    { title: "Request parameters", id: "request-parameters" },
    { title: "Response properties", id: "response-properties" },
  ],
  "/errors": [
    { title: "Status codes", id: "status-codes" },
    { title: "Error types", id: "error-types" },
  ],
  "/webhooks": [
    { title: "Registering webhooks", id: "registering-webhooks" },
    { title: "Event types", id: "event-types" },
    { title: "Payload structure", id: "payload-structure" },
  ],
  "/contacts": [
    { title: "The contact model", id: "the-contact-model" },
    {
      title: "List all contacts",
      id: "list-all-contacts",
      tag: "GET",
      label: "/v1/contacts",
    },
    {
      title: "Create a contact",
      id: "create-a-contact",
      tag: "POST",
      label: "/v1/contacts",
    },
    {
      title: "Retrieve a contact",
      id: "retrieve-a-contact",
      tag: "GET",
      label: "/v1/contacts/:id",
    },
    {
      title: "Update a contact",
      id: "update-a-contact",
      tag: "PUT",
      label: "/v1/contacts/:id",
    },
    {
      title: "Delete a contact",
      id: "delete-a-contact",
      tag: "DELETE",
      label: "/v1/contacts/:id",
    },
  ],
  "/conversations": [
    { title: "The conversation model", id: "the-conversation-model" },
    {
      title: "List all conversations",
      id: "list-all-conversations",
      tag: "GET",
      label: "/v1/conversations",
    },
    {
      title: "Create a conversation",
      id: "create-a-conversation",
      tag: "POST",
      label: "/v1/conversations",
    },
    {
      title: "Delete a conversation",
      id: "delete-a-conversation",
      tag: "DELETE",
      label: "/v1/conversations/:id",
    },
  ],
  "/messages": [
    { title: "The message model", id: "the-message-model" },
    {
      title: "List all messages",
      id: "list-all-messages",
      tag: "GET",
      label: "/v1/messages",
    },
    {
      title: "Send a message",
      id: "send-a-message",
      tag: "POST",
      label: "/v1/messages",
    },
    {
      title: "Retrieve a message",
      id: "retrieve-a-message",
      tag: "GET",
      label: "/v1/messages/:id",
    },
    {
      title: "Update a message",
      id: "update-a-message",
      tag: "PUT",
      label: "/v1/messages/:id",
    },
    {
      title: "Delete a message",
      id: "delete-a-message",
      tag: "DELETE",
      label: "/v1/messages/:id",
    },
  ],
  "/groups": [
    { title: "The group model", id: "the-group-model" },
    {
      title: "List all groups",
      id: "list-all-groups",
      tag: "GET",
      label: "/v1/groups",
    },
    {
      title: "Create a group",
      id: "create-a-group",
      tag: "POST",
      label: "/v1/groups",
    },
  ],
  "/attachments": [
    { title: "The attachment model", id: "the-attachment-model" },
    {
      title: "List all attachments",
      id: "list-all-attachments",
      tag: "GET",
      label: "/v1/attachments",
    },
    {
      title: "Create an attachment",
      id: "create-an-attachment",
      tag: "POST",
      label: "/v1/attachments",
    },
  ],
};

function AppDefaultLayout() {
  return (
    <Providers>
      <div className="w-full">
        <DefaultLayout allSections={allSections}>
          <Outlet />
        </DefaultLayout>
      </div>
    </Providers>
  );
}

function AppChatLayout() {
  return (
    <Providers>
      <div className="w-full">
        <ChatLayout>
          <Outlet />
        </ChatLayout>
      </div>
    </Providers>
  );
}

export default function App() {
  return (
    <Routes>
      <Route element={<AppChatLayout />}>
        <Route path="/" element={<ChatPage />}>
          <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
          <Route path="checkout/:orderIds/payment" element={<OrderPaymentPanel />} />
          <Route path="invoice/:invoiceId" element={<InvoicePanel />} />
        </Route>
        <Route path="/dashboards" element={<div>Dashboard</div>} />
        <Route path="/staff/*" element={<div>Staff</div>} />
        <Route path="/customers/*" element={<div>Customers</div>} />
        <Route path="/catalogs/*" element={<div>Catalogs</div>} />
      </Route>
      <Route element={<AppDefaultLayout />}>
        <Route path="/quickstart" element={<QuickstartPage />} />
        <Route path="/sdks" element={<SdksPage />} />
        <Route path="/authentication" element={<AuthenticationPage />} />
        <Route path="/pagination" element={<PaginationPage />} />
        <Route path="/errors" element={<ErrorsPage />} />
        <Route path="/webhooks" element={<WebhooksPage />} />
        <Route path="/contacts" element={<ContactsPage />} />
        <Route path="/conversations" element={<ConversationsPage />} />
        <Route path="/messages" element={<MessagesPage />} />
        <Route path="/groups" element={<GroupsPage />} />
        <Route path="/attachments" element={<AttachmentsPage />} />
      </Route>
    </Routes>
  );
}
