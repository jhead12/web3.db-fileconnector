import "../styles/globals.scss";
import { Sidebar } from "../components/sidebar.component";
import { Footer } from "../components/footer.component";

import { CeramicWrapper } from "../context";
import type { AppProps } from "next/app";

import React, { useState, useEffect } from "react";

import { useCeramicContext } from "../context";
import { authenticateCeramic } from "../utils";
import AuthPrompt from "./did-select-popup";

type Profile = {
  id?: any;
  name?: string;
  username?: string;
  description?: string;
  gender?: string;
  emoji?: string;
};

const MyApp = ({ Component, pageProps }: AppProps) => {
  const clients = useCeramicContext();
  const { ceramic, composeClient } = clients;
  const [profile, setProfile] = useState<Profile | undefined>();

  // Pages load their data when they mount, which is before sign-in finishes.
  // Changing the page's key after sign-in mounts it again.
  const [signIns, setSignIns] = useState(0);

  const onSignedIn = async () => {
    await getProfile();
    setSignIns((count) => count + 1);
  };

  const handleLogin = async () => {
    await authenticateCeramic(ceramic, composeClient);
    await onSignedIn();
  };

  const getProfile = async () => {
    if (ceramic.did !== undefined) {
      const profile = await composeClient.executeQuery<any>(`
        query {
          viewer {
            id
            basicProfile {
              id
              name
              username
            }
          }
        }
      `);
      localStorage.setItem("viewer", profile?.data?.viewer?.id);

      setProfile(profile?.data?.viewer?.basicProfile);
    }
  };
  // Update to include refresh on auth
  useEffect(() => {
    if (localStorage.getItem("logged_in")) {
      handleLogin();
    }
  }, []);

  return (
    <div>
      <AuthPrompt onSignedIn={onSignedIn} />
      <div className="container">
        <CeramicWrapper>
          <Sidebar
            name={profile?.name}
            username={profile?.username}
            id={profile?.id}
          />
          <div className="body">
            <Component key={signIns} {...pageProps} ceramic />
            <Footer />
          </div>
        </CeramicWrapper>
      </div>
    </div>
  );
};

export default MyApp;
