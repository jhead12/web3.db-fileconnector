import React, { useState, useEffect, useContext } from "react";
import Button from "../components/Button";
import { useGlobal } from "../contexts/Global";
import { OrbisDB } from "@useorbis/db-sdk";
import { OrbisEVMAuth, OrbisSolanaAuth } from "@useorbis/db-sdk/auth";
import { useRouter } from "next/router";
import Alert from "../components/Alert";
import Link from "next/link";
import { OrbisDBLogo } from "../components/Icons";
import styles from "../styles/auth.module.css";

export default function Auth() {
  const { settings, isAdmin, getAdmin, init, isShared } = useGlobal();
  const router = useRouter();
  const [status, setStatus] = useState(0);

  /** Redirect user to home page if connected as admin */
  useEffect(() => {
    if (isAdmin) {
      router.push("/");
    }
  }, [isAdmin]);

  async function login(type) {
    setStatus(1);
    let adminOrbisDB = new OrbisDB({
      ceramic: {
        gateway: settings?.configuration?.ceramic?.node,
      },
      nodes: [
        {
          gateway: "http://localhost:7008",
        },
      ],
    });
    let auth;

    /** Use correct type according to provider */
    switch (type) {
      case "metamask":
        if (!window.ethereum) {
          alert(
            "Metamask not detected. Please install Metamask extension and refresh the page."
          );
          setStatus(3);
          return;
        }
        auth = new OrbisEVMAuth(window.ethereum);
        break;
      case "phantom":
        if (!window.phantom?.solana) {
          alert(
            "Phantom wallet not detected. Please install Phantom extension and refresh the page."
          );
          setStatus(3);
          return;
        }
        auth = new OrbisSolanaAuth(window.phantom.solana as any);
        break;
    }

    // Connect with wallet using OrbisDB / Ceramic to retrieve address / DID
    try {
      const result = await adminOrbisDB.connectUser({
        auth,
        saveSession: false,
      });
      console.log("user:", result);

      // retrieve admins
      let { admins } = await getAdmin();
      console.log("admins:", admins);
      console.log(
        "admins.includes(result.user.did)",
        admins?.includes(result.user.did)
      );
      if (isShared || (result?.user && admins?.includes(result.user.did))) {
        // Save admin session in localstorage
        localStorage.setItem(
          "orbisdb-admin-session",
          result.auth.serializedSession
        );
        init();
        //router.push('/');
      } else {
        setStatus(3);
        if (!result.user) {
          alert("Error connecting to the wallet.");
        } else {
          alert(
            "User isn't one of the admins of the OrbisDB instance. Please connect with a different wallet."
          );
        }
      }
    } catch (e) {
      console.log("Error connecting:", e);
      setStatus(3);
    }
  }

  return (
    <div className={styles.screen}>
      <section className={styles.brand}>
        <div className={styles.mark}>
          <img src="/img/ceramic-logo.png" alt="" width={40} height={40} />
          Built on Ceramic
        </div>
        <div>
          <h1 className={styles.headline}>Your decentralized database</h1>
          <p className={styles.lead}>
            Store and query your data on the Ceramic network, and extend it with
            plugins.
          </p>
        </div>
        <div />
      </section>

      <main className={styles.panel}>
        <OrbisDBLogo />
        <div className={styles.card}>
          <p className="font-medium text-center">Connect to OrbisDB</p>
          <p className="text-base text-slate-600 mb-4 text-center">
            Please connect with your admin DID in order to use this OrbisDB
            instance.
          </p>

          {isShared && (
            <Alert
              className="text-xs mb-4"
              title={
                <>
                  This is a shared OrbisDB instance, if you want to use a
                  dedicated one we recommend visiting our{" "}
                  <Link
                    className="underline"
                    href="https://github.com/OrbisWeb3/orbisdb"
                  >
                    GitHub repository
                  </Link>
                  .
                </>
              }
            />
          )}
          <div className="flex flex-col space-y-1">
            <Button
              title="Connect with Metamask"
              type="metamask"
              status={status}
              onClick={() => login("metamask")}
            />
            <Button
              title="Connect with Phantom"
              type="phantom"
              status={status}
              onClick={() => login("phantom")}
              className="mt-2"
            />
          </div>
        </div>
      </main>
    </div>
  );
}
